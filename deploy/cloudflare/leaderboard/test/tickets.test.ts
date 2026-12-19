import assert from 'node:assert/strict';
import test from 'node:test';
import { dbFirst, dbRun } from '../src/db/client.ts';
import { dayKey, nextUtcMidnight } from '../src/protocol/board.ts';
import { randomHex } from '../src/protocol/crypto.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';

async function readyPlayer(
  h: TestHarness,
  callsign = 'JA1ABC',
): Promise<{ auth: any; playerId: string }> {
  await h.ensureAvailablePacks('AS', 20);
  const reg = await h.register(callsign);
  assert.equal(reg.status, 201, JSON.stringify(reg.body));
  const consent = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  assert.equal(consent.status, 200);
  return { auth: reg.auth, playerId: reg.body.playerId };
}

test('ticket issue returns protocol ticket view and burns pack/reservation', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const issued = await h.issueTicket(player.auth);
  assert.equal(issued.status, 201);
  const t = issued.body;
  for (const key of [
    'ticketId',
    'runId',
    'contestId',
    'modeId',
    'difficultyId',
    'accentId',
    'durationSeconds',
    'stationCallsign',
    'stationContinent',
    'questionSeed',
    'audioSeed',
    'variantNonce',
    'packHash',
    'packLength',
    'maxScore',
    'manifestVersion',
    'rulesetVersion',
    'generatorVersion',
    'contentVersion',
    'seedPoolVersion',
    'startGraceSeconds',
    'submitGraceSeconds',
    'issuedAt',
    'expiresAt',
  ]) {
    assert.ok(key in t, `ticket missing ${key}`);
  }
  assert.equal(t.packObjectKey, undefined);
  assert.equal(t.accentId, 'auto');
  assert.equal(t.startGraceSeconds, 60);
  assert.equal(t.submitGraceSeconds, 30);
  assert.equal(t.expiresAt - t.issuedAt, 1_890_000);
  const row = await dbFirst<{
    status: string;
    ledger_confirmed_at: number | null;
    station_continent: string;
  }>(h.db, 'SELECT * FROM tickets WHERE id = ?', t.ticketId);
  assert.equal(row?.status, 'open');
  assert.equal(row?.ledger_confirmed_at, t.issuedAt);
  const pool = await dbFirst<{ status: string; issued_at: number | null }>(
    h.db,
    'SELECT * FROM seed_pool WHERE pack_hash = ?',
    t.packHash,
  );
  assert.equal(pool?.status, 'issued');
  assert.ok(pool?.issued_at);
  // Ledger event appended before response.
  const ledger = await h.external.issueLedger.list();
  assert.equal(ledger.length, 1);
  assert.equal(ledger[0]?.ticketId, t.ticketId);
  assert.equal(ledger[0]?.packHash, t.packHash);
  assert.equal(ledger[0]?.issueAttemptId.length, 32);
  assert.equal((ledger[0]?.playerRef ?? '').includes(player.playerId), false);
  // Projections written on confirm.
  const packProj = await dbFirst<{ pack_hash: string }>(
    h.db,
    'SELECT pack_hash FROM ledger_issued_packs WHERE pack_hash = ?',
    t.packHash,
  );
  assert.ok(packProj);
  const attemptProj = await dbFirst<{ ticket_id: string }>(
    h.db,
    'SELECT ticket_id FROM ledger_issued_attempts WHERE player_id = ? AND issue_attempt_id = ?',
    player.playerId,
    ledger[0]?.issueAttemptId ?? '',
  );
  assert.equal(attemptProj?.ticket_id, t.ticketId);
  const hw = await dbFirst<{ count: number }>(
    h.db,
    'SELECT count FROM player_quota_high_water WHERE player_id = ? AND utc_day = ?',
    player.playerId,
    dayKey(h.clock.now()),
  );
  assert.equal(hw?.count, 1);
});

test('10 concurrent issue attempts for one player yield a single open ticket', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const beforePacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  const results = await Promise.all(
    Array.from({ length: 10 }, () => h.issueTicket(player.auth)),
  );
  const created = results.filter((r) => r.status === 201);
  assert.equal(created.length, 1);
  for (const other of results) {
    if (other.status !== 201) {
      assert.ok([200, 409].includes(other.status), `status ${other.status}`);
      if (other.status === 409)
        assert.equal(other.body.code, 'open_ticket_exists');
    }
  }
  const openCount = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM tickets WHERE player_id = ? AND status = 'open'`,
    player.playerId,
  );
  assert.equal(openCount?.cnt, 1);
  const used = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM tickets WHERE player_id = ?`,
    player.playerId,
  );
  assert.equal(used?.cnt, 1);
  const afterPacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  assert.equal(
    (beforePacks?.cnt ?? 0) - (afterPacks?.cnt ?? 0),
    1,
    'only one pack consumed',
  );
});

test('concurrent different players never receive the same packHash', async () => {
  const h = await createTestHarness();
  await h.ensureAvailablePacks('AS', 20);
  const players: Array<{ auth: any }> = [];
  for (let i = 0; i < 6; i += 1) {
    const reg = await h.register(`JA${i + 1}ABC`, {
      ip: `203.0.113.${10 + i}`,
    });
    assert.equal(reg.status, 201);
    const consent = await h.json(
      'POST',
      '/api/lb/v1/me/consent',
      { consentVersion: '2026-12-15' },
      { auth: reg.auth },
    );
    assert.equal(consent.status, 200);
    players.push({ auth: reg.auth });
  }
  const results = await Promise.all(players.map((p) => h.issueTicket(p.auth)));
  const hashes = new Set<string>();
  for (const r of results) {
    assert.equal(r.status, 201, JSON.stringify(r.body));
    assert.equal(hashes.has(r.body.packHash), false);
    hashes.add(r.body.packHash);
  }
  assert.equal(hashes.size, 6);
  const tickets = await h.db
    .prepare('SELECT pack_hash, status FROM tickets')
    .all<{ pack_hash: string; status: string }>();
  assert.equal(tickets.results.length, 6);
  for (const t of tickets.results) {
    const pool = await dbFirst<{ status: string }>(
      h.db,
      'SELECT status FROM seed_pool WHERE pack_hash = ?',
      t.pack_hash,
    );
    assert.equal(pool?.status, 'issued');
  }
});

test('quota, budget, pool and frozen failures do not burn packs or quota', async () => {
  // New account quota = 1/day.
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const first = await h.issueTicket(player.auth);
  assert.equal(first.status, 201);
  // Abandon first ticket, then try to issue another same day -> quota exhausted.
  const abandon = await h.json(
    'POST',
    `/api/lb/v1/tickets/${first.body.ticketId}/abandon`,
    {},
    { auth: player.auth },
  );
  assert.equal(abandon.status, 202);
  const beforePacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  const second = await h.issueTicket(player.auth);
  assert.equal(second.status, 429);
  assert.equal(second.body.code, 'player_quota_exhausted');
  assert.ok(second.body.retryAfter > 0);
  const afterPacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  assert.equal(afterPacks?.cnt, beforePacks?.cnt);
  const used = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM tickets WHERE player_id = ?',
    player.playerId,
  );
  assert.equal(used?.cnt, 1);

  // Budget exhausted via high water.
  const hb = await createTestHarness();
  const pb = await readyPlayer(hb);
  await dbRun(
    hb.db,
    `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
     VALUES (?, 'issue', 'global', 1000000, ?)`,
    dayKey(hb.clock.now()),
    hb.clock.now(),
  );
  const beforeB = await dbFirst<{ cnt: number }>(
    hb.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  const budgetFail = await hb.issueTicket(pb.auth);
  assert.equal(budgetFail.status, 429);
  assert.equal(budgetFail.body.code, 'budget_exhausted');
  const afterB = await dbFirst<{ cnt: number }>(
    hb.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  assert.equal(afterB?.cnt, beforeB?.cnt);

  // Pool exhausted for issuance (available rows exist but none match issue_new
  // manifest versions): classified as 429 pool_exhausted, no burn.
  const hp = await createTestHarness();
  const pp = await readyPlayer(hp);
  await dbRun(
    hp.db,
    `UPDATE seed_pool SET manifest_version = 999 WHERE status = 'available'`,
  );
  const beforePool = await dbFirst<{ cnt: number }>(
    hp.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  const poolFail = await hp.issueTicket(pp.auth);
  assert.equal(poolFail.status, 429);
  assert.equal(poolFail.body.code, 'pool_exhausted');
  const afterPool = await dbFirst<{ cnt: number }>(
    hp.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  assert.equal(afterPool?.cnt, beforePool?.cnt);

  // Frozen (readonly) flag blocks with 503.
  const hf = await createTestHarness();
  const pf = await readyPlayer(hf);
  hf.setVar('READONLY_MODE', 'true');
  const frozen = await hf.issueTicket(pf.auth);
  assert.equal(frozen.status, 503);
  assert.equal(frozen.body.code, 'service_frozen');
  const count = await dbFirst<{ cnt: number }>(
    hf.db,
    'SELECT COUNT(*) AS cnt FROM tickets',
  );
  assert.equal(count?.cnt, 0);
});

test('issueAttemptId retry is idempotent and ledger failures never release a ticket', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const attempt = randomHex(32);
  const first = await h.issueTicket(player.auth, { issueAttemptId: attempt });
  assert.equal(first.status, 201);
  const retry = await h.issueTicket(player.auth, { issueAttemptId: attempt });
  assert.equal(retry.status, 200);
  assert.equal(retry.body.ticketId, first.body.ticketId);
  assert.equal(retry.body.runId, first.body.runId);
  const ledgerRows = await h.external.issueLedger.list();
  assert.equal(ledgerRows.length, 1);

  // Ledger unavailable: no ticket response, reservation stays burned, retry repairs.
  const h2 = await createTestHarness();
  const player2 = await readyPlayer(h2);
  const attempt2 = randomHex(32);
  h2.external.issueLedger.faults.failNextAppend = 1;
  const failed = await h2.issueTicket(player2.auth, {
    issueAttemptId: attempt2,
  });
  assert.equal(failed.status, 503);
  assert.equal(failed.body.code, 'not_committed');
  assert.equal(failed.body.ticketId, undefined);
  const reserved = await dbFirst<{
    id: string;
    status: string;
    ledger_confirmed_at: number | null;
  }>(
    h2.db,
    'SELECT * FROM tickets WHERE player_id = ? AND issue_attempt_id = ?',
    player2.playerId,
    attempt2,
  );
  assert.ok(reserved);
  assert.equal(reserved?.status, 'open');
  assert.equal(reserved?.ledger_confirmed_at, null);
  // Unconfirmed ticket cannot start even when its id is guessed.
  const startReserved = await h2.json(
    'POST',
    `/api/lb/v1/tickets/${reserved?.id}/start`,
    {},
    { auth: player2.auth },
  );
  assert.equal(startReserved.status, 409);
  const meBefore = await h2.json('GET', '/api/lb/v1/me', undefined, {
    auth: player2.auth,
  });
  assert.equal(meBefore.body.currentTicket, null);

  // Retry same attempt: repairs ledger + confirm without burning another pack.
  const repaired = await h2.issueTicket(player2.auth, {
    issueAttemptId: attempt2,
  });
  assert.equal(repaired.status, 200);
  assert.equal(repaired.body.ticketId, reserved?.id);
  const repairedRow = await dbFirst<{
    ledger_confirmed_at: number | null;
    issued_at: number | null;
  }>(h2.db, 'SELECT * FROM tickets WHERE id = ?', repaired.body.ticketId);
  assert.ok(repairedRow?.ledger_confirmed_at);
  assert.equal(repairedRow?.issued_at, repairedRow?.ledger_confirmed_at);
  const ledger2 = await h2.external.issueLedger.list();
  assert.equal(ledger2.length, 1);
  const packCount = await dbFirst<{ cnt: number }>(
    h2.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'issued'`,
  );
  assert.equal(packCount?.cnt, 1);

  // Response drop after ledger append: still no ticket response; retry dedupes ledger.
  const h3 = await createTestHarness();
  const player3 = await readyPlayer(h3);
  const attempt3 = randomHex(32);
  h3.external.issueLedger.faults.dropNextResponse = 1;
  const dropped = await h3.issueTicket(player3.auth, {
    issueAttemptId: attempt3,
  });
  assert.equal(dropped.status, 503);
  const ledger3 = await h3.external.issueLedger.list();
  assert.equal(ledger3.length, 1, 'ledger append persisted before drop');
  const recovered = await h3.issueTicket(player3.auth, {
    issueAttemptId: attempt3,
  });
  assert.equal(recovered.status, 200);
  assert.equal((await h3.external.issueLedger.list()).length, 1);
});

test('reservation TTL expiry prevents confirmation and revival', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const attempt = randomHex(32);
  h.external.issueLedger.faults.failNextAppend = 1;
  const failed = await h.issueTicket(player.auth, { issueAttemptId: attempt });
  assert.equal(failed.status, 503);
  h.clock.advance(120_001);
  const retry = await h.issueTicket(player.auth, { issueAttemptId: attempt });
  assert.equal(retry.status, 410);
  assert.equal(retry.body.code, 'ticket_expired');
  const row = await dbFirst<{
    status: string;
    ledger_confirmed_at: number | null;
  }>(
    h.db,
    'SELECT * FROM tickets WHERE player_id = ? AND issue_attempt_id = ?',
    player.playerId,
    attempt,
  );
  assert.equal(row?.status, 'expired');
  assert.equal(row?.ledger_confirmed_at, null);
  assert.equal((await h.external.issueLedger.list()).length, 0);
  // Quota still consumed and pack still issued.
  const quota = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM tickets WHERE player_id = ?',
    player.playerId,
  );
  assert.equal(quota?.cnt, 1);
  const pack = await dbFirst<{ status: string }>(
    h.db,
    `SELECT status FROM seed_pool WHERE status = 'issued'`,
  );
  assert.equal(pack?.status, 'issued');
});

test('start enforces 60s boundary, idempotent replay and body/ownership rules', async () => {
  // Exactly 60000ms -> allowed.
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const issued = await h.issueTicket(player.auth);
  assert.equal(issued.status, 201);
  h.clock.set(issued.body.issuedAt + 60_000);
  const startAtBoundary = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/start`,
    {},
    { auth: player.auth },
  );
  assert.equal(startAtBoundary.status, 200);
  assert.equal(startAtBoundary.body.startedAt, h.clock.now());
  assert.equal(startAtBoundary.body.serverNow, h.clock.now());
  assert.equal(startAtBoundary.body.expiresAt, issued.body.expiresAt);

  // Replay after the 60s start window but before expiresAt returns same anchor.
  h.clock.set(issued.body.issuedAt + 120_000);
  const replay = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/start`,
    {},
    { auth: player.auth },
  );
  assert.equal(replay.status, 200);
  assert.equal(replay.body.startedAt, startAtBoundary.body.startedAt);
  assert.equal(replay.body.serverNow, h.clock.now());

  // 1ms over 60s -> 410 and lazy expired.
  const h2 = await createTestHarness();
  const p2 = await readyPlayer(h2);
  const issued2 = await h2.issueTicket(p2.auth);
  h2.clock.set(issued2.body.issuedAt + 60_001);
  const late = await h2.json(
    'POST',
    `/api/lb/v1/tickets/${issued2.body.ticketId}/start`,
    {},
    { auth: p2.auth },
  );
  assert.equal(late.status, 410);
  assert.equal(late.body.code, 'ticket_expired');
  const row2 = await dbFirst<{ status: string }>(
    h2.db,
    'SELECT status FROM tickets WHERE id = ?',
    issued2.body.ticketId,
  );
  assert.equal(row2?.status, 'expired');

  // Extra field (accentId) rejected with no anchor write.
  const h3 = await createTestHarness();
  const p3 = await readyPlayer(h3);
  const issued3 = await h3.issueTicket(p3.auth);
  h3.clock.set(issued3.body.issuedAt + 1000);
  const withField = await h3.json(
    'POST',
    `/api/lb/v1/tickets/${issued3.body.ticketId}/start`,
    { accentId: 'en' },
    { auth: p3.auth },
  );
  assert.equal(withField.status, 400);
  const row3 = await dbFirst<{ started_at: number | null }>(
    h3.db,
    'SELECT started_at FROM tickets WHERE id = ?',
    issued3.body.ticketId,
  );
  assert.equal(row3?.started_at, null);

  // Non-owner / unknown -> 404 without side effects.
  const other = await readyPlayer(h3, 'JA9XYZ');
  const notMine = await h3.json(
    'POST',
    `/api/lb/v1/tickets/${issued3.body.ticketId}/start`,
    {},
    { auth: other.auth },
  );
  assert.equal(notMine.status, 404);
  const unknown = await h3.json(
    'POST',
    `/api/lb/v1/tickets/tkt_00000000000000000000000000000000/start`,
    {},
    { auth: p3.auth },
  );
  assert.equal(unknown.status, 404);
});

test('abandon consumes ticket, writes settlement outbox, is idempotent and records precheck alerts only', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const issued = await h.issueTicket(player.auth);
  await h.startTicket(player.auth, issued.body);
  const abandon = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/abandon`,
    { reason: 'user' },
    { auth: player.auth },
  );
  assert.equal(abandon.status, 202);
  assert.equal(abandon.body.status, 'consumed');
  assert.equal(abandon.body.consumedReason, 'abandoned');
  const row = await dbFirst<{ status: string; consumed_reason: string }>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    issued.body.ticketId,
  );
  assert.equal(row?.status, 'consumed');
  assert.equal(row?.consumed_reason, 'abandoned');
  const runCount = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM runs',
  );
  assert.equal(runCount?.cnt, 0);
  const outbox = await dbFirst<{
    confirmed_at: number | null;
    event_type: string;
  }>(
    h.db,
    'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
    issued.body.ticketId,
  );
  assert.equal(outbox?.event_type, 'abandoned');
  assert.ok(outbox?.confirmed_at);
  assert.equal((await h.external.settlementLog.list()).length, 1);
  const replay = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/abandon`,
    {},
    { auth: player.auth },
  );
  assert.equal(replay.status, 200);
  assert.equal(replay.body.consumedReason, 'abandoned');

  // precheck_fail only increments an alert counter, never freezes issuance.
  const p2 = await readyPlayer(h, 'JA2ABC');
  const issued2 = await h.issueTicket(p2.auth);
  const precheck = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued2.body.ticketId}/abandon`,
    { reason: 'precheck_fail', precheckReason: 'rtt_too_high' },
    { auth: p2.auth },
  );
  assert.equal(precheck.status, 202);
  const flags = await h.db
    .prepare(`SELECT COUNT(*) AS cnt FROM runtime_flags WHERE value = 'true'`)
    .first<{ cnt: number }>();
  assert.equal(flags?.cnt, 0);
  const counter = await h.db
    .prepare(
      `SELECT COUNT(*) AS cnt FROM rate_counters WHERE scope = 'precheck_fail'`,
    )
    .first<{ cnt: number }>();
  assert.equal(counter?.cnt, 1);
});

test('/me exposes quota and currentTicket only for confirmed open tickets', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const me0 = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: player.auth,
  });
  assert.equal(me0.body.quota.limit, 1);
  assert.equal(me0.body.quota.used, 0);
  assert.equal(me0.body.quota.remaining, 1);
  assert.equal(me0.body.quota.resetsAt, nextUtcMidnight(h.clock.now()));
  assert.equal(me0.body.currentTicket, null);
  const issued = await h.issueTicket(player.auth);
  assert.equal(issued.status, 201);
  const me1 = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: player.auth,
  });
  assert.equal(me1.body.quota.used, 1);
  assert.equal(me1.body.quota.remaining, 0);
  assert.equal(me1.body.currentTicket.ticketId, issued.body.ticketId);
  assert.equal(me1.body.currentTicket.status, 'open');
  assert.equal(me1.body.currentTicket.startedAt, null);
  assert.equal(me1.body.currentTicket.packObjectKey, undefined);
  const started = await h.startTicket(player.auth, issued.body);
  assert.equal(started.status, 200);
  const me2 = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: player.auth,
  });
  assert.equal(me2.body.currentTicket.startedAt, started.body.startedAt);
  // Next UTC day: quota resets to 3 and currentTicket expires past expiry.
  h.clock.set(nextUtcMidnight(h.clock.now()) + 2_000_000);
  const me3 = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: player.auth,
  });
  assert.equal(me3.body.quota.limit, 3);
  assert.equal(me3.body.quota.used, 0);
  assert.equal(me3.body.currentTicket, null);
});

test('supply thresholds gate new issuance without invalidating in-flight tickets', async () => {
  const h = await createTestHarness({
    vars: { SUPPLY_DEFAULT_DAILY_CONSUMPTION: '1' },
  });
  await h.ensureAvailablePacks('AS', 20);
  const reg = await h.register('JA1ABC');
  await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  const issued = await h.issueTicket(reg.auth);
  assert.equal(issued.status, 201);
  // Reduce available pool below 15 days -> new accounts blocked.
  await dbRun(
    h.db,
    `UPDATE seed_pool SET status = 'retired' WHERE status = 'available'`,
  );
  for (let i = 0; i < 12; i += 1) {
    await dbRun(
      h.db,
      `INSERT INTO seed_pool (
         seed, pool_epoch, station_continent, variant_nonce, contest_id, mode_id, difficulty_id,
         ruleset_version, content_version, generator_version, seed_pool_version, manifest_version,
         pack_hash, pack_object_key, pack_length, question_seed, audio_seed, quality_json,
         max_score, pick_rank, status, created_at
       ) VALUES (?, 9, 'AS', ?, 'CQ-WPX', 'run', 'standard', 1, '2026-12-15.v1', 1, 1, 1,
         ?, ?, 6, 1, 1, '{}', 84, ?, 'available', ?)`,
      50000 + i,
      randomHex(32),
      randomHex(64),
      `packs/sha256/${randomHex(64)}`,
      80000 + i,
      h.clock.now(),
    );
  }
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.body.currentTicket.ticketId, issued.body.ticketId);
  // In-flight start still works.
  const started = await h.startTicket(reg.auth, issued.body);
  assert.equal(started.status, 200);
  // New account blocked at <15 remaining days.
  const newReg = await h.register('JA2ABC', { ip: '203.0.113.55' });
  await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: newReg.auth },
  );
  const blocked = await h.issueTicket(newReg.auth);
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.code, 'supply_restricted');
  // Drop pool below 3 -> frozen for everyone.
  await dbRun(
    h.db,
    `UPDATE seed_pool SET status = 'retired' WHERE status = 'available' AND pick_rank >= 80002`,
  );
  const oldReg = await h.register('JA3ABC', { ip: '203.0.113.56' });
  await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: oldReg.auth },
  );
  const frozen = await h.issueTicket(oldReg.auth);
  assert.equal(frozen.status, 503);
  assert.equal(frozen.body.code, 'service_frozen');
});

test('high water projections and ledger issued packs block re-issue', async () => {
  const h = await createTestHarness();
  const player = await readyPlayer(h);
  const now = h.clock.now();
  // Mark player quota high water as already used today.
  await dbRun(
    h.db,
    `INSERT INTO player_quota_high_water (player_id, utc_day, count, updated_at)
     VALUES (?, ?, 1, ?)`,
    player.playerId,
    dayKey(now),
    now,
  );
  const beforePacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  const quotaFail = await h.issueTicket(player.auth);
  assert.equal(quotaFail.status, 429);
  assert.equal(quotaFail.body.code, 'player_quota_exhausted');
  const afterPacks = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available'`,
  );
  assert.equal(afterPacks?.cnt, beforePacks?.cnt);

  // Ledger issued pack projection blocks even when seed_pool row is available.
  const h2 = await createTestHarness();
  const p2 = await readyPlayer(h2);
  const rows = await h2.db
    .prepare(
      `SELECT pack_hash FROM seed_pool WHERE status = 'available' AND station_continent = 'AS'`,
    )
    .all<{ pack_hash: string }>();
  for (const row of rows.results.slice(0, rows.results.length - 1)) {
    await dbRun(
      h2.db,
      `INSERT INTO ledger_issued_packs (pack_hash, ticket_id, restored_from_ledger, updated_at)
       VALUES (?, 'tkt_restored', 1, ?)`,
      row.pack_hash,
      h2.clock.now(),
    );
  }
  const lastRow = rows.results[rows.results.length - 1];
  assert.ok(lastRow);
  const issued = await h2.issueTicket(p2.auth);
  assert.equal(issued.status, 201);
  assert.equal(issued.body.packHash, lastRow?.pack_hash);

  // Used attempt projection blocks reusing an issueAttemptId.
  const p3 = await readyPlayer(h2, 'JA4ABC');
  const usedAttempt = randomHex(32);
  await dbRun(
    h2.db,
    `INSERT INTO ledger_issued_attempts (player_id, issue_attempt_id, ticket_id, pack_hash)
     VALUES (?, ?, 'tkt_old', 'pack_old')`,
    p3.playerId,
    usedAttempt,
  );
  // All remaining packs are blocked by ledger projection -> pool exhausted.
  const attemptRetry = await h2.issueTicket(p3.auth, {
    issueAttemptId: usedAttempt,
  });
  assert.ok([409, 429].includes(attemptRetry.status));
});
