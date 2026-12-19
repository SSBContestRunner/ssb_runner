import assert from 'node:assert/strict';
import test from 'node:test';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import { createIngestWorker } from '../src/ingest.ts';
import { randomHex } from '../src/protocol/crypto.ts';
import type { IngestEnv } from '../src/types.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';

const INGEST_TOKEN = 'ingest-token-0123456789abcdef';

async function setupIngest(h?: TestHarness) {
  const harness = h ?? (await createTestHarness());
  const syn = await harness.addSyntheticPacksMixed(
    ['AF', 'AS', 'EU', 'NA', 'OC', 'SA'],
    { seedPool: false },
  );
  const ingestEnv: IngestEnv = {
    LEADERBOARD_DB: harness.db,
    LEADERBOARD_PACKS: harness.buckets.packs,
    INGEST_TOKEN,
    MANIFEST_TRUST: harness.env.MANIFEST_TRUST,
    ISSUE_NEW_MANIFEST_VERSIONS: harness.env.ISSUE_NEW_MANIFEST_VERSIONS,
    MIN_MANIFEST_VERSION: '1',
    AUDIT_WINDOW_DAYS: '90',
    CONTEST_ID: 'CQ-WPX',
    MODE_ID: 'run',
    DIFFICULTY_ID: 'standard',
    RULESET_VERSION: '1',
    CONTENT_VERSION: '2026-12-15.v1',
    GENERATOR_VERSION: '1',
    SEED_POOL_VERSION: '1',
  };
  const worker = createIngestWorker({ clock: harness.clock });
  const items = syn.entries.map((entry, index) => ({
    seed: 777,
    stationContinent: entry.stationContinent,
    variantNonce: entry.variantNonce,
    contestId: 'CQ-WPX',
    modeId: 'run',
    difficultyId: 'standard',
    rulesetVersion: 1,
    contentVersion: '2026-12-15.v1',
    generatorVersion: 1,
    seedPoolVersion: 1,
    manifestVersion: syn.version,
    packHash: entry.packHash,
    packObjectKey: entry.objectKey,
    packLength: entry.length,
    maxScore: entry.maxScore,
    qualityJson: { score: 1 },
    pickRank: 5000 + index,
    questionSeed: 111 + index,
    audioSeed: 222 + index,
  }));
  const batch = {
    batchId: `batch-${randomHex(8)}`,
    poolEpoch: 7,
    manifestVersion: syn.version,
    items,
  };
  const call = async (
    body: unknown,
    options: {
      token?: string | null;
      path?: string;
      method?: string;
      rawBody?: string;
    } = {},
  ): Promise<{ status: number; body: any }> => {
    const raw = options.rawBody ?? JSON.stringify(body);
    const headers = new Headers();
    headers.set('content-type', 'application/json');
    headers.set('content-length', String(Buffer.byteLength(raw)));
    if (options.token !== null) {
      headers.set('authorization', `Bearer ${options.token ?? INGEST_TOKEN}`);
    }
    headers.set('cf-connecting-ip', '203.0.113.10');
    const method = options.method ?? 'POST';
    const request = new Request(
      `https://app.ssbrunner.com${options.path ?? '/api/lb/ingest/v1/seed-pool/batches'}`,
      {
        method,
        headers,
        body: method === 'GET' || method === 'HEAD' ? undefined : raw,
      },
    );
    const response = await worker.fetch(request, ingestEnv);
    const text = await response.text();
    let parsed: any = null;
    if (text.length > 0) {
      try {
        parsed = JSON.parse(text);
      } catch {
        parsed = text;
      }
    }
    return { status: response.status, body: parsed };
  };
  return { harness, syn, ingestEnv, batch, call, items };
}

test('narrow ingest accepts a valid 6-variant batch and writes only seed_pool + batch audit', async () => {
  const { harness, syn, batch, call } = await setupIngest();
  const before = {
    players: await dbFirst<{ cnt: number }>(
      harness.db,
      'SELECT COUNT(*) AS cnt FROM players',
    ),
    tickets: await dbFirst<{ cnt: number }>(
      harness.db,
      'SELECT COUNT(*) AS cnt FROM tickets',
    ),
    runs: await dbFirst<{ cnt: number }>(
      harness.db,
      'SELECT COUNT(*) AS cnt FROM runs',
    ),
  };
  const res = await call(batch);
  assert.equal(res.status, 201, JSON.stringify(res.body));
  assert.equal(res.body.inserted, 6);
  assert.equal(res.body.status, 'inserted');
  const rows = await dbAll<Record<string, any>>(
    harness.db,
    'SELECT * FROM seed_pool WHERE pool_epoch = 7 ORDER BY station_continent',
  );
  assert.equal(rows.length, 6);
  assert.equal(new Set(rows.map((r) => r.station_continent)).size, 6);
  assert.ok(rows.every((r) => r.status === 'available'));
  assert.ok(rows.every((r) => r.manifest_version === syn.version));
  assert.ok(rows.every((r) => r.pick_rank >= 5000 && r.pick_rank < 5006));
  const audit = await dbFirst<Record<string, any>>(
    harness.db,
    'SELECT * FROM seed_pool_batches WHERE batch_id = ?',
    batch.batchId,
  );
  assert.equal(audit?.item_count, 6);
  assert.equal(audit?.manifest_version, syn.version);
  assert.equal(audit?.actor, 'ingest');
  // No writes to tickets/runs/players.
  for (const table of ['players', 'tickets', 'runs'] as const) {
    const after = await dbFirst<{ cnt: number }>(
      harness.db,
      `SELECT COUNT(*) AS cnt FROM ${table}`,
    );
    assert.equal(after?.cnt, before[table]?.cnt, `${table} untouched`);
  }
  // Duplicate batchId is idempotent.
  const dup = await call(batch);
  assert.equal(dup.status, 200);
  assert.equal(dup.body.status, 'duplicate');
  assert.equal(dup.body.inserted, 0);
  const count = await dbFirst<{ cnt: number }>(
    harness.db,
    'SELECT COUNT(*) AS cnt FROM seed_pool WHERE pool_epoch = 7',
  );
  assert.equal(count?.cnt, 6);
});

test('ingest rejects unauthorized access, other routes/tables and malformed batches', async () => {
  const { harness, batch, call, syn } = await setupIngest();
  // Wrong or missing credential.
  const noAuth = await call(batch, { token: null });
  assert.equal(noAuth.status, 401);
  const badAuth = await call(batch, { token: 'wrong-token-value-123456789' });
  assert.equal(badAuth.status, 401);
  // Other routes / methods rejected (no arbitrary table commands).
  const otherRoute = await call(batch, { path: '/api/lb/ingest/v1/tickets' });
  assert.equal(otherRoute.status, 404);
  const adminRoute = await call(batch, {
    path: '/api/lb/ingest/v1/seed-pool/batches?table=players',
  });
  assert.equal(adminRoute.status, 404);
  const getMethod = await call(batch, { method: 'GET' });
  assert.equal(getMethod.status, 404);
  // Unknown field / table command in body rejected.
  const extra = await call({ ...batch, table: 'tickets' });
  assert.equal(extra.status, 400);
  const extraItem = await call({
    ...batch,
    items: batch.items.map((item: any, i: number) =>
      i === 0 ? { ...item, column: 'token_hash' } : item,
    ),
  });
  assert.equal(extraItem.status, 400);

  const mutateItem = (index: number, patch: Record<string, unknown>) => ({
    ...batch,
    batchId: `batch-${randomHex(8)}`,
    items: batch.items.map((item: any, i: number) =>
      i === index ? { ...item, ...patch } : item,
    ),
  });
  // Missing pickRank or null/zero.
  const missingPick = mutateItem(0, { pickRank: undefined });
  delete missingPick.items[0].pickRank;
  assert.equal((await call(missingPick)).status, 400);
  assert.equal((await call(mutateItem(0, { pickRank: null }))).status, 400);
  assert.equal((await call(mutateItem(0, { pickRank: 0 }))).status, 400);
  // Wrong number of variants / duplicate continent / mismatched seeds.
  const five = {
    ...batch,
    batchId: `batch-${randomHex(8)}`,
    items: batch.items.slice(0, 5),
  };
  assert.equal((await call(five)).status, 400);
  const dupPack = {
    ...batch,
    batchId: `batch-${randomHex(8)}`,
    items: batch.items.map((item: any, i: number) =>
      i === 1 ? { ...item, pickRank: 6001 } : item,
    ),
  };
  // Two items share packHash -> duplicate pack hash.
  dupPack.items[1] = {
    ...batch.items[0],
    pickRank: 6002,
  };
  const dupPackRes = await call(dupPack);
  assert.equal(dupPackRes.status, 409);
  assert.equal(dupPackRes.body.code, 'duplicate_pack_hash');
  const dupRank = mutateItem(1, { pickRank: 5000 });
  const dupRankRes = await call(dupRank);
  assert.equal(dupRankRes.status, 409);
  assert.equal(dupRankRes.body.code, 'duplicate_pick_rank');
  const diffSeed = mutateItem(1, { seed: 778 });
  assert.equal((await call(diffSeed)).status, 400);
  // Item field mismatching manifest entry.
  const badEntry = mutateItem(0, { variantNonce: randomHex(32) });
  assert.equal((await call(badEntry)).status, 400);
  // Nothing was written by any negative case.
  const rows = await dbAll(
    harness.db,
    'SELECT batch_id FROM seed_pool_batches',
  );
  assert.equal(rows.length, 0);
  const pool = await dbAll(harness.db, 'SELECT pack_hash FROM seed_pool');
  assert.equal(pool.length, 0);
  void syn;
});

test('ingest validates manifest signature/expiry and pack object integrity and D1 history uniqueness', async () => {
  // Duplicate packHash already in seed_pool history.
  {
    const { harness, batch, call } = await setupIngest();
    const first = await call(batch);
    assert.equal(first.status, 201);
    const second = await call({
      ...batch,
      batchId: `batch-${randomHex(8)}`,
      poolEpoch: 8,
      items: batch.items.map((item: any, i: number) => ({
        ...item,
        pickRank: 7000 + i,
        questionSeed: 300 + i,
      })),
    });
    assert.equal(second.status, 409);
    assert.equal(second.body.code, 'duplicate_pack_hash');
    void harness;
  }
  // Duplicate packHash against ledger_issued_packs.
  {
    const { harness, batch, call } = await setupIngest();
    await dbRun(
      harness.db,
      `INSERT INTO ledger_issued_packs (pack_hash, ticket_id, restored_from_ledger, updated_at)
       VALUES (?, 'tkt_old', 0, ?)`,
      batch.items[0]!.packHash,
      harness.clock.now(),
    );
    const res = await call(batch);
    assert.equal(res.status, 409);
    assert.equal(res.body.code, 'duplicate_pack_hash');
  }
  // Duplicate pick_rank already in seed_pool.
  {
    const { harness, batch, call, syn } = await setupIngest();
    const entry = syn.entries[0]!;
    await dbRun(
      harness.db,
      `INSERT INTO seed_pool (
         seed, pool_epoch, station_continent, variant_nonce, contest_id, mode_id, difficulty_id,
         ruleset_version, content_version, generator_version, seed_pool_version, manifest_version,
         pack_hash, pack_object_key, pack_length, question_seed, audio_seed, quality_json,
         max_score, pick_rank, status, created_at
       ) VALUES (999, 1, ?, ?, 'CQ-WPX', 'run', 'standard', 1, '2026-12-15.v1', 1, 1, ?,
         ?, ?, ?, 1, 1, '{}', ?, 5000, 'available', ?)`,
      entry.stationContinent,
      entry.variantNonce,
      syn.version,
      randomHex(64),
      `packs/sha256/${randomHex(64)}`,
      entry.length,
      entry.maxScore,
      harness.clock.now(),
    );
    const res = await call(batch);
    assert.equal(res.status, 409);
    assert.equal(res.body.code, 'duplicate_pick_rank');
  }
  // Bad manifest signature.
  {
    const { harness, batch, call, syn } = await setupIngest();
    const key = `manifests/v${syn.version}.json`;
    const object = await harness.buckets.packs.get(key);
    const manifest = JSON.parse(await object!.text()) as Record<string, any>;
    manifest.signature = 'A'.repeat(86);
    await harness.buckets.packs.put(key, JSON.stringify(manifest));
    const res = await call(batch);
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'manifest_untrusted');
  }
  // Expired manifest.
  {
    const { harness, batch, call } = await setupIngest();
    harness.clock.advance(200 * 86_400_000);
    const res = await call(batch);
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'manifest_untrusted');
  }
  // Corrupted pack object bytes.
  {
    const { harness, batch, call } = await setupIngest();
    await harness.buckets.packs.put(
      batch.items[0]!.packObjectKey,
      new Uint8Array([9, 9, 9]),
    );
    const res = await call(batch);
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'pack_integrity_failed');
  }
});

test('ingest rejects batches for manifest versions not in issue_new', async () => {
  const { batch, call } = await setupIngest();
  const res = await call({
    ...batch,
    batchId: `batch-${randomHex(8)}`,
    manifestVersion: 1,
    items: batch.items.map((item: any) => ({
      ...item,
      manifestVersion: 1,
    })),
  });
  assert.equal(res.status, 503);
  assert.equal(res.body.code, 'manifest_untrusted');
});
