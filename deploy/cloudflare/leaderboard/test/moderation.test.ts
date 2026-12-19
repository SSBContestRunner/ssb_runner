import assert from 'node:assert/strict';
import test from 'node:test';
import { closeUnresolvedQuarantine } from '../src/admin/queue.ts';
import { parseConfig } from '../src/config.ts';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import { callsignTombstoneHmac } from '../src/lifecycle/callsign.ts';
import { DOMAIN_MANIFEST } from '../src/protocol/constants.ts';
import {
  base64UrlEncode,
  randomHex,
  sha256Hex,
} from '../src/protocol/crypto.ts';
import { domainBytes } from '../src/protocol/lbc1.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';
import {
  canonicalBoardKey,
  insertRunRow,
  recomputeRun,
} from './harness/payloads.ts';

const QUERY_ALL =
  '/api/lb/v1/leaderboards?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1&window=all';

async function dualApprove(
  h: TestHarness,
  action: string,
  target: string,
  params: Record<string, unknown> = {},
  proposer = 'alice',
  approver = 'bob',
): Promise<{
  create: { status: number; body: any };
  approve: { status: number; body: any };
}> {
  const create = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action, target, params, reason: 'test' },
    { headers: await h.adminHeaders(proposer) },
  );
  const approve = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders(approver) },
  );
  return { create, approve };
}

async function playerWithBoard(
  h: TestHarness,
  callsign = 'JA1ABC',
  options: { createRun?: boolean } = {},
) {
  const reg = await h.register(callsign);
  assert.equal(reg.status, 201, JSON.stringify(reg.body));
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000 - 3_600_000;
  // Use direct runs with explicit created_at not available for register; tokens
  // unaffected. Board runs use player_id.
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    await insertRunRow(h, {
      playerId: reg.body.playerId,
      boardKey,
      verifiedScore: 70 + r,
      verifiedQsoCount: 4,
      startedAt: endedAt - 1_800_000,
      endedAt,
      stationCallsign: callsign,
    });
  }
  await recomputeRun(h, reg.body.playerId, boardKey, base + 2000);
  void options;
  return { reg, boardKey, base };
}

test('admin authentication rejects missing/invalid/expired JWT and ordinary user tokens', async () => {
  const h = await createTestHarness();
  const missing = await h.json('POST', '/api/lb/v1/admin/approvals', {
    action: 'reconcile',
    target: 'x',
  });
  assert.equal(missing.status, 401);
  const reg = await h.register('JA1ABC');
  const ordinary = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    { auth: reg.auth },
  );
  assert.equal(ordinary.status, 401);
  const expired = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    {
      headers: {
        'cf-access-jwt-assertion': await h.adminJwt('alice', {
          expOffsetSec: -10,
        }),
      },
    },
  );
  assert.equal(expired.status, 401);
  const wrongAud = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    {
      headers: {
        'cf-access-jwt-assertion': await h.adminJwt('alice', {
          aud: 'other-aud',
        }),
      },
    },
  );
  assert.equal(wrongAud.status, 401);
  const wrongIss = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    {
      headers: {
        'cf-access-jwt-assertion': await h.adminJwt('alice', {
          iss: 'https://evil.example',
        }),
      },
    },
  );
  assert.equal(wrongIss.status, 401);
  // Tampered signature.
  const valid = await h.adminJwt('alice');
  const parts = valid.split('.');
  const tampered = `${parts[0]}.${parts[1]}.${base64UrlEncode(new Uint8Array(64))}`;
  const badSig = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    { headers: { 'cf-access-jwt-assertion': tampered } },
  );
  assert.equal(badSig.status, 401);
  const ok = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'x' },
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(ok.status, 201);
});

test('dual approval requires a different second operator and rejects unknown actions', async () => {
  const h = await createTestHarness();
  const create = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'reconcile', target: 'boards' },
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(create.status, 201);
  const same = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(same.status, 403);
  assert.equal(same.body.code, 'approval_forbidden');
  const other = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders('bob') },
  );
  assert.equal(other.status, 200);
  assert.equal(other.body.status, 'approved');
  const repeat = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders('carol') },
  );
  assert.equal(repeat.status, 409);
  assert.equal(repeat.body.code, 'approval_conflict');
  const unknown = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action: 'drop_table', target: 'players' },
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(unknown.status, 400);
  const list = await h.json('GET', '/api/lb/v1/admin/approvals', undefined, {
    headers: await h.adminHeaders('alice'),
  });
  assert.equal(list.status, 200);
  assert.ok(list.body.approvals.length >= 1);
  const audit = await h.json(
    'GET',
    '/api/lb/v1/admin/audit?limit=10',
    undefined,
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(audit.status, 200);
  const auditText = JSON.stringify(audit.body);
  assert.equal(auditText.includes('seedHex'), false);
});

test('review approve/reject/keep transitions update runs, boards, epoch, audit and security log', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const reg = await h.register('JA1ABC');
  const base = 1_767_225_600_000 - 3_600_000;
  const makeQuarantined = async (offset: number, score: number) => {
    const endedAt = base + offset;
    const runId = await insertRunRow(h, {
      playerId: reg.body.playerId,
      boardKey,
      status: 'quarantined',
      initialStatus: 'quarantined',
      verifiedScore: score,
      verifiedQsoCount: 4,
      startedAt: endedAt - 1_800_000,
      endedAt,
      riskScore: 2,
      riskFlags: JSON.stringify(['high_answer_rate']),
    });
    return { runId, endedAt };
  };
  const r1 = await makeQuarantined(1000, 80);
  const r2 = await makeQuarantined(2000, 70);
  const r3 = await makeQuarantined(3000, 60);
  const epochBefore = (
    await dbFirst<{ epoch: number }>(
      h.db,
      'SELECT epoch FROM cache_epoch WHERE id = 1',
    )
  )?.epoch;
  // Approve r1.
  const approve = await dualApprove(h, 'review', r1.runId, {
    runId: r1.runId,
    decision: 'approve',
    note: 'looks fine',
  });
  assert.equal(
    approve.approve.status,
    200,
    JSON.stringify(approve.approve.body),
  );
  const run1 = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    r1.runId,
  );
  assert.equal(run1?.status, 'verified');
  assert.equal(run1?.review_action, 'approve');
  assert.equal(run1?.reviewed_by, 'bob');
  assert.equal(run1?.review_reason, null);
  const boards = await dbAll<Record<string, any>>(
    h.db,
    'SELECT * FROM player_board_scores WHERE player_id = ? ORDER BY window_key',
    reg.body.playerId,
  );
  assert.equal(boards.length, 3);
  assert.ok(boards.every((b) => b.run_count === 1 && b.top1 === 80));
  const epochAfter = (
    await dbFirst<{ epoch: number }>(
      h.db,
      'SELECT epoch FROM cache_epoch WHERE id = 1',
    )
  )?.epoch;
  assert.ok((epochAfter ?? 0) > (epochBefore ?? 0));
  assert.ok(
    h.external.securityLog.events.some(
      (e) =>
        e.type === 'review' &&
        e.entityId === r1.runId &&
        e.state === 'verified',
    ),
  );
  // Reject r2.
  const reject = await dualApprove(h, 'review', r2.runId, {
    runId: r2.runId,
    decision: 'reject',
    note: 'cheating pattern',
  });
  assert.equal(reject.approve.status, 200);
  const run2 = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    r2.runId,
  );
  assert.equal(run2?.status, 'rejected');
  assert.equal(run2?.review_reason, 'cheating pattern');
  assert.equal(run2?.review_action, 'reject');
  // Keep r3 -> stays quarantined.
  const keep = await dualApprove(h, 'review', r3.runId, {
    runId: r3.runId,
    decision: 'keep',
    note: 'still reviewing',
  });
  assert.equal(keep.approve.status, 200);
  const run3 = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    r3.runId,
  );
  assert.equal(run3?.status, 'quarantined');
  assert.equal(run3?.review_action, 'keep');
  // Board still contains only r1.
  const boardsAfter = await dbAll<Record<string, any>>(
    h.db,
    `SELECT * FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(boardsAfter[0]?.run_count, 1);
  assert.equal(boardsAfter[0]?.top1, 80);
  // Audit trail.
  const auditRows = await dbAll<Record<string, any>>(
    h.db,
    `SELECT * FROM admin_audit WHERE action = 'review' ORDER BY created_at`,
  );
  assert.ok(auditRows.length >= 3);
});

test('concurrent double approval only applies the transition once', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const reg = await h.register('JA1ABC');
  const endedAt = 1_767_225_600_000 - 1_800_000;
  const runId = await insertRunRow(h, {
    playerId: reg.body.playerId,
    boardKey,
    status: 'quarantined',
    initialStatus: 'quarantined',
    verifiedScore: 75,
    verifiedQsoCount: 4,
    startedAt: endedAt - 1_800_000,
    endedAt,
    riskScore: 1,
  });
  const create = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    {
      action: 'review',
      target: runId,
      params: { runId, decision: 'approve' },
    },
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(create.status, 201);
  const [a, b] = await Promise.all([
    h.json(
      'POST',
      `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
      {},
      { headers: await h.adminHeaders('bob') },
    ),
    h.json(
      'POST',
      `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
      {},
      { headers: await h.adminHeaders('carol') },
    ),
  ]);
  const statuses = [a.status, b.status].sort((x, y) => x - y);
  assert.equal(
    statuses.filter((s) => s === 200).length,
    1,
    JSON.stringify(statuses),
  );
  const run = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM runs WHERE id = ?',
    runId,
  );
  assert.equal(run?.status, 'verified');
  const boards = await dbAll<Record<string, any>>(
    h.db,
    `SELECT * FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(boards.length, 1);
  assert.equal(boards[0]?.top1, 75);
});

test('ban/unban recompute all boards, write audit/security log and do not restore quota', async () => {
  const h = await createTestHarness();
  const { reg, boardKey } = await playerWithBoard(h, 'JA1ABC');
  const card = await dbFirst<{ used: number }>(
    h.db,
    `SELECT COUNT(*) AS used FROM tickets WHERE player_id = ?`,
    reg.body.playerId,
  );
  const ban = await dualApprove(h, 'ban', reg.body.playerId, {
    playerId: reg.body.playerId,
  });
  assert.equal(ban.approve.status, 200, JSON.stringify(ban.approve.body));
  const player = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM players WHERE id = ?',
    reg.body.playerId,
  );
  assert.equal(player?.status, 'banned');
  const rows = await dbAll(
    h.db,
    'SELECT * FROM player_board_scores WHERE player_id = ?',
    reg.body.playerId,
  );
  assert.equal(rows.length, 0);
  // Public board excludes banned player.
  const publicBoard = await h.json('GET', QUERY_ALL);
  assert.equal(publicBoard.body.total, 0);
  // Quota/tickets untouched.
  const usedAfter = await dbFirst<{ used: number }>(
    h.db,
    `SELECT COUNT(*) AS used FROM tickets WHERE player_id = ?`,
    reg.body.playerId,
  );
  assert.equal(usedAfter?.used, card?.used);
  // Unban restores materialized boards.
  const unban = await dualApprove(h, 'unban', reg.body.playerId, {
    playerId: reg.body.playerId,
  });
  assert.equal(unban.approve.status, 200);
  const rowsAfter = await dbAll<Record<string, any>>(
    h.db,
    `SELECT * FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(rowsAfter.length, 1);
  assert.equal(rowsAfter[0]?.run_count, 3);
  void boardKey;
});

test('admin hide/unhide, reset recovery, revoke pack and flags work through dual approval', async () => {
  const h = await createTestHarness();
  const { reg } = await playerWithBoard(h, 'JA1ABC');
  const run = await dbFirst<{ id: string }>(
    h.db,
    'SELECT id FROM runs WHERE player_id = ? LIMIT 1',
    reg.body.playerId,
  );
  assert.ok(run);
  // Hide as admin.
  const hide = await dualApprove(h, 'hide', run.id, {
    runId: run.id,
  });
  assert.equal(hide.approve.status, 200, JSON.stringify(hide.approve.body));
  const hiddenRow = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    run.id,
  );
  assert.equal(hiddenRow?.visibility, 'hidden');
  assert.equal(hiddenRow?.hidden_by, 'admin');
  const hiddenBoard = await dbFirst<{ run_count: number }>(
    h.db,
    `SELECT run_count FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(hiddenBoard?.run_count, 2);
  const unhide = await dualApprove(h, 'unhide', run.id, { runId: run.id });
  assert.equal(unhide.approve.status, 200);
  assert.equal(
    (
      await dbFirst<{ visibility: string }>(
        h.db,
        'SELECT visibility FROM runs WHERE id = ?',
        run.id,
      )
    )?.visibility,
    'public',
  );

  // Reset recovery invalidates old token, returns new code once, audits without secret.
  h.external.securityLog.faults.failNextAppend = 0;
  const reset = await dualApprove(h, 'reset_recovery', reg.body.playerId, {
    playerId: reg.body.playerId,
  });
  assert.equal(reset.approve.status, 200, JSON.stringify(reset.approve.body));
  const newCode = reset.approve.body.result.recoveryCode as string;
  assert.match(newCode, /^[A-Z2-7]{16}$/);
  assert.equal(
    (await h.json('GET', '/api/lb/v1/me', undefined, { auth: reg.auth }))
      .status,
    401,
  );
  const auditRows = await dbAll<Record<string, any>>(
    h.db,
    'SELECT * FROM admin_audit',
  );
  const auditText = JSON.stringify(auditRows);
  assert.equal(auditText.includes(newCode), false);
  assert.equal(auditText.includes(String(reg.body.recoveryCode)), false);
  // Recover with new code on a fresh harness? Current harness hostMode web issues
  // cookie; call recover and verify 200.
  const rec = await h.json('POST', '/api/lb/v1/me/token/recover', {
    playerId: reg.body.playerId,
    recoveryCode: newCode,
  });
  assert.equal(rec.status, 200);

  // Revoke pack: available -> revoked; issued cannot be revoked.
  const pack = await h.db
    .prepare(
      `SELECT pack_hash, status FROM seed_pool WHERE status = 'available' LIMIT 1`,
    )
    .first<{ pack_hash: string; status: string }>();
  if (pack) {
    const revoke = await dualApprove(h, 'revoke_pack', pack.pack_hash, {
      packHash: pack.pack_hash,
    });
    assert.equal(
      revoke.approve.status,
      200,
      JSON.stringify(revoke.approve.body),
    );
    const after = await dbFirst<{ status: string }>(
      h.db,
      'SELECT status FROM seed_pool WHERE pack_hash = ?',
      pack.pack_hash,
    );
    assert.equal(after?.status, 'revoked');
  }
  await dbRun(
    h.db,
    `INSERT INTO seed_pool (
       seed, pool_epoch, station_continent, variant_nonce, contest_id, mode_id, difficulty_id,
       ruleset_version, content_version, generator_version, seed_pool_version, manifest_version,
       pack_hash, pack_object_key, pack_length, question_seed, audio_seed, quality_json,
       max_score, pick_rank, status, created_at
     ) VALUES (99001, 9, 'AS', ?, 'CQ-WPX', 'run', 'standard', 1, '2026-12-15.v1', 1, 1, 1,
       ?, ?, 6, 1, 1, '{}', 84, 99001, 'issued', ?)`,
    randomHex(32),
    randomHex(64),
    `packs/sha256/${randomHex(64)}`,
    h.clock.now(),
  );
  const issuedHash = (
    await dbFirst<{ pack_hash: string }>(
      h.db,
      'SELECT pack_hash FROM seed_pool WHERE pick_rank = 99001',
    )
  )?.pack_hash;
  const revokeIssued = await dualApprove(h, 'revoke_pack', issuedHash!, {
    packHash: issuedHash,
  });
  assert.notEqual(revokeIssued.approve.status, 200);
  assert.equal(
    (
      await dbFirst<{ status: string }>(
        h.db,
        'SELECT status FROM seed_pool WHERE pack_hash = ?',
        issuedHash,
      )
    )?.status,
    'issued',
  );

  // Flags: readonly on, then unfreeze via dual approval.
  const flags = await dualApprove(h, 'flags', 'runtime_flags', {
    flags: { readonlyMode: true },
  });
  assert.equal(flags.approve.status, 200);
  const health = await h.json('GET', '/api/lb/v1/health');
  assert.equal(health.body.readonly, true);
  const unfreeze = await dualApprove(h, 'unfreeze', 'runtime_flags', {});
  assert.equal(
    unfreeze.approve.status,
    200,
    JSON.stringify(unfreeze.approve.body),
  );
  const health2 = await h.json('GET', '/api/lb/v1/health');
  assert.equal(health2.body.readonly, false);
});

test('manifest rebind requires new manifest to cover all available rows with identical entries', async () => {
  const h = await createTestHarness();
  const syn = await h.addSyntheticPacks(4, { seedPool: true });
  const versionA = syn.version;
  const availableBefore = await dbAll<{ pack_hash: string }>(
    h.db,
    `SELECT pack_hash FROM seed_pool WHERE status = 'available' AND manifest_version = ?`,
    versionA,
  );
  assert.equal(availableBefore.length, 4);
  // Build version B manifest covering the exact same entries signed with a new key.
  const versionB = versionA + 50;
  const keyPair = (await crypto.subtle.generateKey({ name: 'Ed25519' }, true, [
    'sign',
    'verify',
  ])) as CryptoKeyPair;
  const publicRaw = new Uint8Array(
    await crypto.subtle.exportKey('raw', keyPair.publicKey),
  );
  const buildManifest = async (
    version: number,
    entries: typeof syn.entries,
    signWith: CryptoKey,
  ) => {
    const unsigned = {
      alg: 'Ed25519',
      manifestVersion: version,
      issuedAt: 1_767_225_600_000,
      expiresAt: 1_782_777_600_000,
      minManifestVersion: 1,
      entries: entries.map((e) => ({
        packHash: e.packHash,
        objectKey: e.objectKey,
        length: e.length,
        maxScore: e.maxScore,
        stationContinent: e.stationContinent,
        variantNonce: e.variantNonce,
      })),
    };
    const bytes = domainBytes(DOMAIN_MANIFEST, unsigned);
    const sig = await crypto.subtle.sign(
      { name: 'Ed25519' },
      signWith,
      bytes as unknown as BufferSource,
    );
    return {
      ...unsigned,
      signature: base64UrlEncode(new Uint8Array(sig)),
    };
  };
  const goodManifest = await buildManifest(
    versionB,
    syn.entries,
    keyPair.privateKey,
  );
  const trust = JSON.parse(String(h.env.MANIFEST_TRUST)) as {
    minManifestVersion: number;
    versions: Record<string, any>;
  };
  trust.versions[String(versionB)] = {
    keyId: `rebind-key-${versionB}`,
    alg: 'Ed25519',
    publicKey: base64UrlEncode(publicRaw),
    acceptExisting: true,
    issueNew: true,
  };
  h.setVar('MANIFEST_TRUST', JSON.stringify(trust));
  h.setVar('ISSUE_NEW_MANIFEST_VERSIONS', JSON.stringify([versionA, versionB]));
  // Negative: manifest signed by the wrong (previous) key must fail.
  const wrongKey = (await crypto.subtle.generateKey({ name: 'Ed25519' }, true, [
    'sign',
    'verify',
  ])) as CryptoKeyPair;
  const badManifest = await buildManifest(
    versionB,
    syn.entries,
    wrongKey.privateKey,
  );
  await h.buckets.packs.put(
    `manifests/v${versionB}.json`,
    JSON.stringify(badManifest),
  );
  const badRebind = await dualApprove(
    h,
    'rebind_manifest',
    `${versionA}->${versionB}`,
    {
      fromVersion: versionA,
      toVersion: versionB,
    },
  );
  assert.notEqual(badRebind.approve.status, 200);
  const stillOld = await dbAll<{ manifest_version: number }>(
    h.db,
    `SELECT manifest_version FROM seed_pool WHERE status = 'available' AND pack_hash = ?`,
    syn.entries[0]!.packHash,
  );
  assert.equal(stillOld[0]?.manifest_version, versionA);

  // Positive: valid new manifest -> all available rows switched atomically.
  await h.buckets.packs.put(
    `manifests/v${versionB}.json`,
    JSON.stringify(goodManifest),
  );
  const goodRebind = await dualApprove(
    h,
    'rebind_manifest',
    `${versionA}->${versionB}`,
    {
      fromVersion: versionA,
      toVersion: versionB,
    },
  );
  assert.equal(
    goodRebind.approve.status,
    200,
    JSON.stringify(goodRebind.approve.body),
  );
  assert.equal(goodRebind.approve.body.result.rebound, 4);
  const rowsAfter = await dbAll<{ manifest_version: number }>(
    h.db,
    `SELECT manifest_version FROM seed_pool WHERE status = 'available' AND manifest_version = ?`,
    versionB,
  );
  assert.equal(rowsAfter.length, 4);
  const oldRows = await dbAll<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM seed_pool WHERE status = 'available' AND manifest_version = ?`,
    versionA,
  );
  assert.equal(oldRows[0]?.cnt, 0);

  // Negative: new manifest missing an available packHash -> rejected & audited.
  const missingEntry = syn.entries.slice(0, 3);
  const versionC = versionB + 1;
  const partialManifest = await buildManifest(
    versionC,
    missingEntry,
    keyPair.privateKey,
  );
  trust.versions[String(versionC)] = {
    keyId: `rebind-key-${versionC}`,
    alg: 'Ed25519',
    publicKey: base64UrlEncode(publicRaw),
    acceptExisting: true,
    issueNew: true,
  };
  h.setVar('MANIFEST_TRUST', JSON.stringify(trust));
  h.setVar('ISSUE_NEW_MANIFEST_VERSIONS', JSON.stringify([versionB, versionC]));
  await h.buckets.packs.put(
    `manifests/v${versionC}.json`,
    JSON.stringify(partialManifest),
  );
  const partial = await dualApprove(
    h,
    'rebind_manifest',
    `${versionB}->${versionC}`,
    {
      fromVersion: versionB,
      toVersion: versionC,
    },
  );
  assert.notEqual(partial.approve.status, 200);
  const failedAudit = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM admin_audit WHERE action = 'rebind_manifest_failed'`,
  );
  assert.equal(failedAudit?.cnt, 1);
});

test('callsign claim approval transfers binding, permanently excludes old callsign runs and isolates accounts', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  // Holder registers JA2XYZ with 3 runs.
  const holderReg = await h.register('JA2XYZ');
  assert.equal(holderReg.status, 201);
  const base = 1_767_225_600_000 - 3_600_000;
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    await insertRunRow(h, {
      playerId: holderReg.body.playerId,
      boardKey,
      verifiedScore: 60 + r,
      verifiedQsoCount: 3,
      startedAt: endedAt - 1_800_000,
      endedAt,
      stationCallsign: 'JA2XYZ',
    });
  }
  await recomputeRun(h, holderReg.body.playerId, boardKey, base + 2000);
  // Claimant registers JA1ABC.
  const claimantReg = await h.register('JA1ABC', { ip: '203.0.113.20' });
  assert.equal(claimantReg.status, 201);
  const claim = await h.json(
    'POST',
    '/api/lb/v1/me/callsign/claim',
    { callsign: 'ja2xyz', evidenceRef: 'license-verification-ref' },
    { auth: claimantReg.auth },
  );
  assert.equal(claim.status, 201, JSON.stringify(claim.body));
  assert.equal(claim.body.status, 'pending');
  // Claim application does not change bindings or scores.
  const holderBefore = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    holderReg.body.playerId,
  );
  assert.equal(holderBefore?.station_callsign, 'JA2XYZ');
  assert.equal(holderBefore?.binding_version, 1);
  // Duplicate pending claim for same target rejected.
  const dup = await h.json(
    'POST',
    '/api/lb/v1/me/callsign/claim',
    { callsign: 'JA2XYZ', evidenceRef: 'another' },
    { auth: holderReg.auth },
  );
  assert.equal(dup.status, 409);
  // Reject flow leaves everything untouched.
  const firstClaimId = claim.body.claimId as string;
  const rejectClaim = await dualApprove(h, 'claim_decision', firstClaimId, {
    claimId: firstClaimId,
    decision: 'reject',
  });
  assert.equal(rejectClaim.approve.status, 200);
  assert.equal(
    (
      await dbFirst<{ station_callsign: string }>(
        h.db,
        'SELECT station_callsign FROM players WHERE id = ?',
        holderReg.body.playerId,
      )
    )?.station_callsign,
    'JA2XYZ',
  );

  // New claim -> approve.
  const claim2 = await h.json(
    'POST',
    '/api/lb/v1/me/callsign/claim',
    { callsign: 'JA2XYZ', evidenceRef: 'license-verification-ref-2' },
    { auth: claimantReg.auth },
  );
  assert.equal(claim2.status, 201);
  const cfgResult = parseConfig(h.env as unknown as Record<string, unknown>);
  assert.equal(cfgResult.ok, true);
  if (!cfgResult.ok) return;
  // Pre-existing misplaced tombstone for target should be removed by approval.
  const targetHmac = await callsignTombstoneHmac(cfgResult.config, 'JA2XYZ');
  await dbRun(
    h.db,
    `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
     VALUES (?, 1, 'change_callsign', ?, ?)`,
    targetHmac,
    h.clock.now() - 1000,
    h.clock.now() + 90 * 86_400_000,
  );
  const approve = await dualApprove(h, 'claim_decision', claim2.body.claimId, {
    claimId: claim2.body.claimId,
    decision: 'approve',
  });
  assert.equal(
    approve.approve.status,
    200,
    JSON.stringify(approve.approve.body),
  );
  const holderAfter = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    holderReg.body.playerId,
  );
  assert.equal(holderAfter?.station_callsign, null);
  assert.equal(holderAfter?.name_norm, null);
  assert.equal(holderAfter?.station_continent, null);
  assert.equal(holderAfter?.callsign_verified, 0);
  assert.equal(holderAfter?.binding_version, 2);
  assert.equal(holderAfter?.display_name, null);
  const claimantAfter = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    claimantReg.body.playerId,
  );
  assert.equal(claimantAfter?.station_callsign, 'JA2XYZ');
  assert.equal(claimantAfter?.name_norm, 'JA2XYZ');
  assert.equal(claimantAfter?.station_continent, 'AS');
  assert.equal(claimantAfter?.callsign_verified, 1);
  assert.equal(claimantAfter?.binding_version, 2);
  // Old holder's disputed runs permanently ineligible and removed from boards.
  const holderRuns = await dbAll<{ leaderboard_eligible: number }>(
    h.db,
    'SELECT leaderboard_eligible FROM runs WHERE player_id = ?',
    holderReg.body.playerId,
  );
  assert.equal(holderRuns.length, 3);
  for (const run of holderRuns) assert.equal(run.leaderboard_eligible, 0);
  assert.equal(
    (
      await dbAll(
        h.db,
        'SELECT * FROM player_board_scores WHERE player_id = ?',
        holderReg.body.playerId,
      )
    ).length,
    0,
  );
  // Claimant's previous callsign tombstoned; target tombstone deleted.
  const claimantPrevHmac = await callsignTombstoneHmac(
    cfgResult.config,
    'JA1ABC',
  );
  const oldTomb = await dbFirst<{ name_hmac: string; source: string }>(
    h.db,
    'SELECT * FROM deleted_callsigns WHERE name_hmac = ?',
    claimantPrevHmac,
  );
  assert.ok(oldTomb);
  assert.equal(oldTomb?.source, 'claim');
  const removedTargetTomb = await dbFirst<{ name_hmac: string }>(
    h.db,
    'SELECT * FROM deleted_callsigns WHERE name_hmac = ?',
    targetHmac,
  );
  assert.equal(removedTargetTomb, null);
  // Accounts and credentials remain isolated: old holder token still only accesses self.
  const holderMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: holderReg.auth,
  });
  assert.equal(holderMe.status, 200);
  assert.equal(holderMe.body.publicId, holderReg.body.publicId);
  assert.equal(holderMe.body.stationCallsign, null);
  const claimantMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: claimantReg.auth,
  });
  assert.equal(claimantMe.status, 200);
  assert.equal(claimantMe.body.publicId, claimantReg.body.publicId);
  assert.equal(claimantMe.body.stationCallsign, 'JA2XYZ');
  // Historical runs from old holder are still owned by old holder (not visible to claimant).
  const holderRunId = (
    await dbFirst<{ id: string }>(
      h.db,
      'SELECT id FROM runs WHERE player_id = ? LIMIT 1',
      holderReg.body.playerId,
    )
  )?.id;
  const otherDetail = await h.json(
    'GET',
    `/api/lb/v1/runs/${holderRunId}`,
    undefined,
    { auth: claimantReg.auth },
  );
  assert.equal(otherDetail.status, 404);
});

test('quarantine queue SLA and 30-day unresolved closure without auto promotion', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  const boardKey = await canonicalBoardKey();
  const now = h.clock.now();
  const runOld = await insertRunRow(h, {
    playerId: reg.body.playerId,
    boardKey,
    status: 'quarantined',
    initialStatus: 'quarantined',
    verifiedScore: 70,
    verifiedQsoCount: 3,
    startedAt: now - 40 * 86_400_000,
    endedAt: now - 40 * 86_400_000 + 1_800_000,
    riskScore: 2,
    riskFlags: JSON.stringify(['answer_burst']),
    quarantinedAt: now - 31 * 86_400_000,
  });
  const runRecent = await insertRunRow(h, {
    playerId: reg.body.playerId,
    boardKey,
    status: 'quarantined',
    initialStatus: 'quarantined',
    verifiedScore: 80,
    verifiedQsoCount: 4,
    startedAt: now - 3 * 86_400_000,
    endedAt: now - 3 * 86_400_000 + 1_800_000,
    riskScore: 5,
    riskFlags: JSON.stringify(['high_answer_rate']),
    quarantinedAt: now - 3 * 86_400_000,
  });
  const queue = await h.json('GET', '/api/lb/v1/admin/quarantine', undefined, {
    headers: await h.adminHeaders('alice'),
  });
  assert.equal(queue.status, 200);
  // Higher risk first; both visible before closure; old one overdue for first review.
  assert.equal(queue.body.items[0].runId, runRecent);
  const oldItem = queue.body.items.find((i: any) => i.runId === runOld);
  assert.ok(oldItem);
  assert.equal(oldItem.firstReviewOverdue, true);
  assert.equal(oldItem.closeUnresolvedDue, true);
  assert.equal(oldItem.closeUnresolvedAt, now - 86_400_000 + 0);
  // Close unresolved: stays quarantined, review_action=closed_unresolved, removed from queue.
  const closed = await closeUnresolvedQuarantine(h.db, now);
  assert.equal(closed, 1);
  const runAfter = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    runOld,
  );
  assert.equal(runAfter?.status, 'quarantined');
  assert.equal(runAfter?.review_action, 'closed_unresolved');
  const queue2 = await h.json('GET', '/api/lb/v1/admin/quarantine', undefined, {
    headers: await h.adminHeaders('alice'),
  });
  assert.equal(queue2.body.items.length, 1);
  assert.equal(queue2.body.items[0].runId, runRecent);
  const queueClosed = await h.json(
    'GET',
    '/api/lb/v1/admin/quarantine?includeClosed=1',
    undefined,
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(queueClosed.body.items.length, 2);
  // Not auto-promoted to boards.
  const boards = await dbAll(
    h.db,
    'SELECT * FROM player_board_scores WHERE player_id = ?',
    reg.body.playerId,
  );
  assert.equal(boards.length, 0);
});

test('supply status endpoint and top-10 sampling dedupe runs across windows', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000; // 2026-01-01T00:00Z
  const runIds: string[] = [];
  for (let p = 0; p < 4; p += 1) {
    const reg = await h.register(`JA${p + 1}ABC`);
    for (let r = 0; r < 6; r += 1) {
      const endedAt = base + p * 1000 + r * 100;
      runIds.push(
        await insertRunRow(h, {
          playerId: reg.body.playerId,
          boardKey,
          verifiedScore: 100 - p * 10 - r,
          verifiedQsoCount: 6 - (r % 2),
          startedAt: endedAt - 1_800_000,
          endedAt,
        }),
      );
    }
    await recomputeRun(h, reg.body.playerId, boardKey, base + p * 1000);
  }
  const supply = await h.json('GET', '/api/lb/v1/admin/supply', undefined, {
    headers: await h.adminHeaders('alice'),
  });
  assert.equal(supply.status, 200);
  assert.ok(supply.body.globalAvailable >= 0);
  assert.ok(supply.body.budget);
  assert.equal(Array.isArray(supply.body.alerts), true);
  const supplyText = JSON.stringify(supply.body);
  assert.equal(supplyText.includes('secret'), false);
  const sampling = await h.json(
    'GET',
    '/api/lb/v1/admin/sampling?day=2026-01-01',
    undefined,
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(sampling.status, 200);
  const sampled: string[] = sampling.body.sampledRunIds;
  assert.ok(sampled.length > 0);
  assert.equal(new Set(sampled).size, sampled.length, 'deduped by runId');
  assert.ok(sampled.length <= 30);
  assert.equal(
    sampled.every((id) => runIds.includes(id)),
    true,
  );
  assert.ok(
    sampling.body.coverage.sampled <=
      sampling.body.coverage.totalEligibleTopEntries,
  );
  assert.ok(sampling.body.perWindow.all > 0);
  void sha256Hex;
});
