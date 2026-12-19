import assert from 'node:assert/strict';
import test from 'node:test';
import { parseConfig } from '../src/config.ts';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import { randomHex } from '../src/protocol/crypto.ts';
import { computeSupplyStatus } from '../src/tickets/supply.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';
import {
  canonicalBoardKey,
  insertRunRow,
  recomputeRun,
  setupPlayerWithTicket,
  submitPayload,
} from './harness/payloads.ts';

const QUERY_ALL =
  '/api/lb/v1/leaderboards?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1&window=all';

async function configOf(h: TestHarness) {
  const cfg = parseConfig(h.env as unknown as Record<string, unknown>);
  assert.equal(cfg.ok, true);
  if (!cfg.ok) throw new Error('invalid config');
  return cfg.config;
}

async function dualApprove(
  h: TestHarness,
  action: string,
  target: string,
  params: Record<string, unknown> = {},
) {
  const create = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    { action, target, params, reason: 'ops-test' },
    { headers: await h.adminHeaders('alice') },
  );
  assert.equal(create.status, 201, JSON.stringify(create.body));
  const approve = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders('bob') },
  );
  return approve;
}

async function runScheduled(h: TestHarness): Promise<void> {
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
}

test('reconcileAfterRestore requires readonly freeze and admin access', async () => {
  const h = await createTestHarness();
  const noAdmin = await h.json('POST', '/api/lb/v1/admin/reconcile', {});
  assert.equal(noAdmin.status, 401);
  const notFrozen = await h.json(
    'POST',
    '/api/lb/v1/admin/reconcile',
    {},
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(notFrozen.status, 409);
  assert.equal(notFrozen.body.code, 'conflict');
  await dualApprove(h, 'flags', 'runtime_flags', {
    flags: { readonlyMode: true },
  });
  const frozen = await h.json(
    'POST',
    '/api/lb/v1/admin/reconcile',
    {},
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(frozen.status, 200, JSON.stringify(frozen.body));
  const report = frozen.body;
  for (const key of [
    'issuedPacksBlocked',
    'attemptsRestored',
    'quotaHighWater',
    'budgetHighWater',
    'frozenTickets',
    'replayedOutcomes',
    'unresolved',
    'boardsRebuilt',
  ]) {
    assert.ok(key in report, `report missing ${key}`);
  }
  assert.deepEqual(report.unresolved, []);
  // Still readonly until a dual-approved unfreeze.
  const health = await h.json('GET', '/api/lb/v1/health');
  assert.equal(health.body.readonly, true);
  const unfreeze = await dualApprove(h, 'unfreeze', 'runtime_flags');
  assert.equal(unfreeze.status, 200);
  const health2 = await h.json('GET', '/api/lb/v1/health');
  assert.equal(health2.body.readonly, false);
});

test('snapshot restore blocks re-issuing ledger packs, attempts, quota/budget high water and restores settled runs', async () => {
  const h = await createTestHarness();
  await h.ensureAvailablePacks('AS', 20);
  const reg = await h.register('JA1ABC');
  assert.equal(reg.status, 201);
  await h.consent(reg.auth);
  // Snapshot AFTER registration and pool seeding, BEFORE ticket issuance.
  const snapshot = await h.snapshotDb();

  const issued = await h.issueTicket(reg.auth);
  assert.equal(issued.status, 201, JSON.stringify(issued.body));
  const ledgerBefore = await h.external.issueLedger.list();
  const attemptId = ledgerBefore[0]!.issueAttemptId;
  const packHash = issued.body.packHash as string;
  const started = await h.startTicket(reg.auth, issued.body);
  assert.equal(started.status, 200);
  const { buildPayload } = await import('./harness/payloads.ts');
  const pack = h.packsByHash.get(packHash);
  assert.ok(pack);
  const payload = buildPayload(issued.body, pack);
  const submitted = await submitPayload(h, reg.auth, issued.body, payload, {
    submitAt: started.body.startedAt + 1_800_100,
  });
  assert.equal(submitted.status, 200, JSON.stringify(submitted.body));
  const runId = issued.body.runId as string;
  const snapshotBeforeRestore = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM seed_pool WHERE pack_hash = ?',
    packHash,
  );
  assert.equal(snapshotBeforeRestore?.status, 'issued');

  // Simulate D1 rollback to earlier snapshot, then freeze read-only.
  h.restoreDb(snapshot);
  await dbRun(
    h.db,
    `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
     VALUES ('readonly_mode', 'true', ?, 'ops')`,
    h.clock.now(),
  );
  const preReconcile = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM seed_pool WHERE pack_hash = ?',
    packHash,
  );
  assert.equal(
    preReconcile?.status,
    'available',
    'snapshot rolled back pack status',
  );
  const preRun = await dbFirst(h.db, 'SELECT id FROM runs WHERE id = ?', runId);
  assert.equal(preRun, null);

  const reconcile = await h.json(
    'POST',
    '/api/lb/v1/admin/reconcile',
    {},
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(reconcile.status, 200, JSON.stringify(reconcile.body));
  const report = reconcile.body;
  assert.ok(report.issuedPacksBlocked >= 1);
  assert.ok(report.attemptsRestored >= 1);
  assert.ok(report.quotaHighWater >= 1);
  assert.ok(report.budgetHighWater >= 1);
  assert.ok(report.replayedOutcomes >= 1);
  assert.ok(report.boardsRebuilt >= 1);
  assert.deepEqual(report.unresolved, []);
  // Unfreeze through dual approval before testing issuance paths.
  const unfreeze = await dualApprove(h, 'unfreeze', 'runtime_flags');
  assert.equal(unfreeze.status, 200, JSON.stringify(unfreeze.body));

  // Issued pack projection blocks reuse even if seed_pool row is re-marked available.
  const packProj = await dbFirst<{ pack_hash: string }>(
    h.db,
    'SELECT pack_hash FROM ledger_issued_packs WHERE pack_hash = ?',
    packHash,
  );
  assert.ok(packProj);
  const poolAfter = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM seed_pool WHERE pack_hash = ?',
    packHash,
  );
  assert.equal(poolAfter?.status, 'issued');
  // Even deleting the seed_pool row and re-importing it as available cannot reissue.
  await dbRun(
    h.db,
    'UPDATE seed_pool SET status = ? WHERE pack_hash = ?',
    'available',
    packHash,
  );
  // Quota high water restored: new attempt today is rejected.
  const retryNew = await h.issueTicket(reg.auth);
  assert.equal(retryNew.status, 429);
  assert.equal(retryNew.body.code, 'player_quota_exhausted');
  // Old attempt projection blocks burning a new pack with that attempt too.
  const retrySameAttempt = await h.issueTicket(reg.auth, {
    issueAttemptId: attemptId,
  });
  assert.ok([429, 409].includes(retrySameAttempt.status));
  // Advancing to next UTC day resets quota but the already-issued pack is skipped.
  h.clock.advance(86_400_000);
  const nextDay = await h.issueTicket(reg.auth);
  assert.equal(nextDay.status, 201, JSON.stringify(nextDay.body));
  assert.notEqual(nextDay.body.packHash, packHash);
  // Restored run belongs to player and materialized board row exists.
  const run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    runId,
  );
  assert.equal(run?.player_id, reg.body.playerId);
  assert.equal(run?.status, 'verified');
  assert.equal(run?.verified_score, 84);
  const boards = await dbAll<Record<string, any>>(
    h.db,
    'SELECT * FROM player_board_scores WHERE player_id = ?',
    reg.body.playerId,
  );
  assert.ok(boards.length >= 1);
  assert.equal(boards.find((b) => b.window_key === 'all')?.top1, 84);
  // Old refreshed token? Not rotated in this scenario: snapshot token still valid.
  // (Security replay scenario is covered below.)
});

test('reconcile freezes open tickets and replays credential/state security log events conservatively', async () => {
  const h = await createTestHarness();
  await h.ensureAvailablePacks('AS', 20);
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000 - 3_600_000;

  const regA = await h.register('JA1ABC', { ip: '203.0.113.11' });
  await h.consent(regA.auth);
  const regB = await h.register('JA1WB', { ip: '203.0.113.12' });
  await h.consent(regB.auth);
  const regC = await h.register('JA1CC', { ip: '203.0.113.13' });
  await h.consent(regC.auth);
  const regD = await h.register('JA1DD', { ip: '203.0.113.14' });
  await h.consent(regD.auth);
  const regE = await h.register('JA1EE', { ip: '203.0.113.15' });
  await h.consent(regE.auth);
  // A has an open ticket.
  const issued = await h.issueTicket(regA.auth);
  assert.equal(issued.status, 201);
  // B has a verified run that will be hidden after the snapshot.
  const runB = await insertRunRow(h, {
    playerId: regB.body.playerId,
    boardKey,
    verifiedScore: 77,
    verifiedQsoCount: 4,
    startedAt: base - 1_800_000,
    endedAt: base,
    stationCallsign: 'JA1WB',
  });
  await recomputeRun(h, regB.body.playerId, boardKey, base);
  // D is pending deletion in the snapshot; an intent-only cancel must not loosen it.
  await dbRun(
    h.db,
    `UPDATE players SET status = 'pending_deletion', delete_requested_at = ?, purge_after = ? WHERE id = ?`,
    h.clock.now(),
    h.clock.now() + 7 * 86_400_000,
    regD.body.playerId,
  );
  const snapshot = await h.snapshotDb();

  // Changes AFTER snapshot:
  // 1. A rotates token (committed credential event, version 2).
  const rotateA = await h.json(
    'POST',
    '/api/lb/v1/me/token/rotate',
    {},
    {
      auth: regA.auth,
    },
  );
  assert.equal(rotateA.status, 200);
  const newAuthA = h.extractCookies(rotateA.response);
  const newSessionA = newAuthA.session ?? '';
  // 2. B is banned.
  const banB = await dualApprove(h, 'ban', regB.body.playerId, {
    playerId: regB.body.playerId,
  });
  assert.equal(banB.status, 200);
  // 3. B's run is hidden as admin.
  const hideB = await dualApprove(h, 'hide', runB, { runId: runB });
  assert.equal(hideB.status, 200);
  // 4. E requests deletion (committed) and is purged after snapshot.
  const delE = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: regE.body.recoveryCode },
    { auth: regE.auth },
  );
  assert.equal(delE.status, 202);
  // 5. Inject intent-only security events:
  //    - C token rotate intent-only -> old token must be invalidated.
  const now = h.clock.now();
  await h.external.securityLog.append({
    eventId: `evt_${randomHex(32)}`,
    phase: 'intent',
    type: 'token_rotate',
    playerId: regC.body.playerId,
    version: 2,
    state: 'rotated',
    ts: now,
  });
  //    - D delete cancel intent-only (loosening) -> must NOT restore active.
  await h.external.securityLog.append({
    eventId: `evt_${randomHex(32)}`,
    phase: 'intent',
    type: 'delete_cancel',
    playerId: regD.body.playerId,
    state: 'active',
    ts: now,
  });
  // 6. A intent-only hide_callsign (tightening) should be applied.
  await h.external.securityLog.append({
    eventId: `evt_${randomHex(32)}`,
    phase: 'intent',
    type: 'hide_callsign',
    playerId: regA.body.playerId,
    state: 'hidden',
    ts: now,
  });

  // Restore snapshot and reconcile.
  h.restoreDb(snapshot);
  await dbRun(
    h.db,
    `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
     VALUES ('readonly_mode', 'true', ?, 'ops')`,
    h.clock.now(),
  );
  const reconcile = await h.json(
    'POST',
    '/api/lb/v1/admin/reconcile',
    {},
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(reconcile.status, 200, JSON.stringify(reconcile.body));
  const report = reconcile.body;
  assert.ok(report.frozenTickets >= 1, 'open snapshot ticket frozen');

  // A's open ticket is frozen: /me returns no currentTicket, start/confirm refused.
  const frozenTicket = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM tickets WHERE id = ?',
    issued.body.ticketId,
  );
  assert.equal(frozenTicket?.status, 'frozen');
  // A's snapshot token was rotated after snapshot -> invalidated (401).
  const oldTokenMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: regA.auth,
  });
  assert.equal(oldTokenMe.status, 401);
  // But recovery still works (token_rotate does not replace recovery code).
  const recoveredA = await h.json('POST', '/api/lb/v1/me/token/recover', {
    playerId: regA.body.playerId,
    recoveryCode: regA.body.recoveryCode,
  });
  assert.equal(recoveredA.status, 200, JSON.stringify(recoveredA.body));
  const recoveredAuth = h.extractCookies(recoveredA.response);
  void newSessionA;
  // Intent-only hide_callsign tightening applied.
  const meA = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: recoveredAuth,
  });
  assert.equal(meA.status, 200);
  assert.equal(meA.body.hideCallsign, true);
  assert.equal(meA.body.currentTicket, null);
  const startFrozen = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/start`,
    {},
    { auth: recoveredAuth },
  );
  assert.equal(startFrozen.status, 503);
  assert.equal(startFrozen.body.code, 'outcome_unknown');

  // B banned and run hidden applied.
  const playerB = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM players WHERE id = ?',
    regB.body.playerId,
  );
  assert.equal(playerB?.status, 'banned');
  const runBRow = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    runB,
  );
  assert.equal(runBRow?.visibility, 'hidden');
  assert.equal(runBRow?.hidden_by, 'admin');
  const mineB = await h.json(
    'GET',
    '/api/lb/v1/leaderboards/mine?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1&window=all',
    undefined,
    { auth: regB.auth },
  );
  assert.equal(mineB.status, 403);

  // C intent-only token rotation invalidates credentials.
  const tokenC = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: regC.auth,
  });
  assert.equal(tokenC.status, 401);
  const playerC = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    regC.body.playerId,
  );
  assert.equal(playerC?.token_expires_at, 0);
  assert.ok((playerC?.token_version ?? 0) >= 2);

  // D pending deletion + intent-only cancel (loosening) is not applied automatically.
  const playerD = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM players WHERE id = ?',
    regD.body.playerId,
  );
  assert.equal(playerD?.status, 'pending_deletion');

  // E deletion/purge continues: reconcile replays purge (pending with purge_after=ts)
  // and the next scheduled purge deletes E and creates a tombstone.
  const playerE = await dbFirst<{ status: string; purge_after: number | null }>(
    h.db,
    'SELECT status, purge_after FROM players WHERE id = ?',
    regE.body.playerId,
  );
  assert.equal(playerE?.status, 'pending_deletion');
  // Advance past the 7-day deletion grace period replayed from the security log.
  h.clock.advance(7 * 86_400_000 + 1);
  await runScheduled(h);
  const playerEAfter = await dbFirst(
    h.db,
    'SELECT id FROM players WHERE id = ?',
    regE.body.playerId,
  );
  assert.equal(playerEAfter, null);
  const tombCount = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM deleted_callsigns',
  );
  assert.ok((tombCount?.cnt ?? 0) >= 1);

  // Unrelated public board no longer shows hidden run.
  const publicBoard = await h.json('GET', QUERY_ALL);
  assert.equal(publicBoard.body.total, 0);
});

test('reconcile reports unresolved when external ledgers are unavailable and stays readonly', async () => {
  const h = await createTestHarness();
  await dualApprove(h, 'flags', 'runtime_flags', {
    flags: { readonlyMode: true },
  });
  h.external.issueLedger.faults.failNextList = true;
  const reconcile = await h.json(
    'POST',
    '/api/lb/v1/admin/reconcile',
    {},
    {
      headers: await h.adminHeaders('alice'),
    },
  );
  assert.equal(reconcile.status, 200);
  assert.ok(reconcile.body.unresolved.includes('issue_ledger_unavailable'));
  const health = await h.json('GET', '/api/lb/v1/health');
  assert.equal(health.body.readonly, true);
});

test('supply status thresholds, budget and precheck_fail alert-only behavior', async () => {
  const h = await createTestHarness();
  const config = await configOf(h);
  await h.ensureAvailablePacks('AS', 20);
  // Leave exactly 10 available packs -> 10 remaining days.
  const keepRows = await dbAll<{ pick_rank: number }>(
    h.db,
    `SELECT pick_rank FROM seed_pool WHERE status = 'available' ORDER BY pick_rank LIMIT 10`,
  );
  const keepRanks = keepRows.map((r) => r.pick_rank);
  await dbRun(
    h.db,
    `UPDATE seed_pool SET status = 'retired'
     WHERE status = 'available'
       AND pick_rank NOT IN (${keepRanks.map(() => '?').join(', ')})`,
    ...keepRanks,
  );
  const now = h.clock.now();
  let status = await computeSupplyStatus(h.db, now, config);
  assert.equal(status.globalAvailable, 10);
  // 10 available days -> stopNewAccounts threshold, but not frozen.
  assert.equal(status.thresholds.stopNewAccounts, true);
  assert.equal(status.thresholds.stopNewTickets, false);
  assert.ok(status.alerts.includes('supply_stop_new_accounts'));
  // Record precheck_fail -> only an alert, never auto-disable.
  const { incrementDailyCounter } = await import('../src/http/rateLimit.ts');
  await incrementDailyCounter(h.db, config, 'precheck_fail', 'all', now);
  status = await computeSupplyStatus(h.db, now, config);
  assert.ok(status.alerts.includes('precheck_fail_observed'));
  assert.equal(
    await dbFirst(
      h.db,
      `SELECT key FROM runtime_flags WHERE key = 'readonly_mode'`,
    ),
    null,
  );
  // Empty pool -> frozen thresholds and pool_empty alert.
  await dbRun(h.db, `UPDATE seed_pool SET status = 'retired'`);
  status = await computeSupplyStatus(h.db, now, config);
  assert.equal(status.thresholds.stopNewTickets, true);
  assert.ok(status.alerts.includes('pool_empty'));
  assert.equal(status.budget.limit, 0);
});

test('scheduled maintenance retries pending settlement outbox and expires details', async () => {
  const h = await createTestHarness();
  const f = await setupPlayerWithTicket(h, 'JA1ABC', { poolCount: 1 });
  h.external.settlementLog.faults.failNextAppend = 1;
  const pending = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(pending.status, 202);
  await runScheduled(h);
  const outbox = await dbFirst<{ confirmed_at: number | null }>(
    h.db,
    'SELECT confirmed_at FROM settlement_outbox WHERE ticket_id = ?',
    f.ticket.ticketId,
  );
  assert.ok(outbox?.confirmed_at, 'scheduled retry confirms pending outbox');
  assert.equal((await h.external.settlementLog.list()).length, 1);
  // Detail expiry removes R2 object past retention.
  const run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  h.clock.set((run?.detail_expires_at ?? 0) + 1);
  await runScheduled(h);
  assert.equal(await h.buckets.details.head(run!.detail_key), null);
  const after = await dbFirst<{ detail_key: string | null }>(
    h.db,
    'SELECT detail_key FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.equal(after?.detail_key, null);
});
