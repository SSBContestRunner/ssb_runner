import assert from 'node:assert/strict';
import test from 'node:test';
import { parseConfig } from '../src/config.ts';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import { callsignTombstoneHmac } from '../src/lifecycle/callsign.ts';
import { randomHex } from '../src/protocol/crypto.ts';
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

async function registerWithConsent(h: TestHarness, callsign: string) {
  const reg = await h.register(callsign);
  assert.equal(reg.status, 201, JSON.stringify(reg.body));
  const consent = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  assert.equal(consent.status, 200);
  return reg;
}

test('callsign change enforces 7-day cooldown, tombstones old callsign, updates continent and versions without rewriting snapshots', async () => {
  const h = await createTestHarness();
  await h.addSyntheticPacksMixed([
    ...Array.from({ length: 20 }, () => 'AS' as const),
    ...Array.from({ length: 20 }, () => 'NA' as const),
  ]);
  const reg = await registerWithConsent(h, 'JA1ABC');
  const cfg = await configOf(h);
  // Within cooldown -> 409.
  const tooEarly = await h.json(
    'POST',
    '/api/lb/v1/me/callsign',
    { callsign: 'W1AW', recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(tooEarly.status, 409);
  assert.equal(tooEarly.body.code, 'callsign_cooldown');
  assert.ok(tooEarly.body.retryAfter > 0);

  // Issue + abandon a ticket so we can check snapshot immutability.
  h.clock.advance(7 * 86_400_000 + 1);
  const issued = await h.issueTicket(reg.auth);
  assert.equal(issued.status, 201, JSON.stringify(issued.body));
  const abandoned = await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued.body.ticketId}/abandon`,
    {},
    { auth: reg.auth },
  );
  assert.equal(abandoned.status, 202);
  // Open ticket blocks callsign change.
  const issued2 = await h.issueTicket(reg.auth);
  assert.equal(issued2.status, 201);
  const blocked = await h.json(
    'POST',
    '/api/lb/v1/me/callsign',
    { callsign: 'W1AW', recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(blocked.status, 409);
  assert.equal(blocked.body.code, 'open_ticket_exists');
  // Abandon second ticket; then wrong recovery rejected without side effects.
  await h.json(
    'POST',
    `/api/lb/v1/tickets/${issued2.body.ticketId}/abandon`,
    {},
    { auth: reg.auth },
  );
  const wrongRecovery = await h.json(
    'POST',
    '/api/lb/v1/me/callsign',
    { callsign: 'W1AW', recoveryCode: 'WRONGCODE1234567' },
    { auth: reg.auth },
  );
  assert.equal(wrongRecovery.status, 403);
  assert.equal(wrongRecovery.body.code, 'recovery_code_invalid');

  // Successful change JA1ABC -> W1AW (NA).
  const changed = await h.json(
    'POST',
    '/api/lb/v1/me/callsign',
    { callsign: 'w1aw', recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(changed.status, 200, JSON.stringify(changed.body));
  assert.equal(changed.body.stationCallsign, 'W1AW');
  assert.equal(changed.body.stationContinent, 'NA');
  assert.equal(changed.body.callsignVerified, false);
  const player = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    reg.body.playerId,
  );
  assert.equal(player?.station_callsign, 'W1AW');
  assert.equal(player?.name_norm, 'W1AW');
  assert.equal(player?.station_continent, 'NA');
  assert.equal(player?.binding_version, 2);
  assert.equal(player?.callsign_verified, 0);
  assert.equal(player?.display_name, 'W1AW');
  // Tombstone stored as HMAC only, no plaintext.
  const tomb = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM deleted_callsigns',
  );
  assert.equal(tomb?.name_hmac, await callsignTombstoneHmac(cfg, 'JA1ABC'));
  assert.equal(tomb?.source, 'change_callsign');
  assert.equal(JSON.stringify(tomb).includes('JA1ABC'), false);
  // Old callsign blocked for new registrations; new callsign held.
  const oldReg = await h.register('JA1ABC', { ip: '203.0.113.77' });
  assert.equal(oldReg.status, 409);
  // Historical ticket snapshot unchanged.
  const oldTicket = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    issued.body.ticketId,
  );
  assert.equal(oldTicket?.station_callsign, 'JA1ABC');
  // New ticket uses the new callsign/continent/binding version.
  const newTicket = await h.issueTicket(reg.auth);
  assert.equal(newTicket.status, 201, JSON.stringify(newTicket.body));
  assert.equal(newTicket.body.stationCallsign, 'W1AW');
  assert.equal(newTicket.body.stationContinent, 'NA');
  const newTicketRow = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    newTicket.body.ticketId,
  );
  assert.equal(newTicketRow?.binding_version, 2);
  // Security log contains no plaintext callsign.
  const logText = JSON.stringify(h.external.securityLog.events);
  assert.equal(logText.includes('JA1ABC'), false);
  assert.equal(logText.includes('W1AW'), false);
});

test('privacy toggle persists hideCallsign, audits and advances cache epoch', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  const before = await dbFirst<{ epoch: number }>(
    h.db,
    'SELECT epoch FROM cache_epoch WHERE id = 1',
  );
  const wrong = await h.json(
    'POST',
    '/api/lb/v1/me/privacy',
    { hideCallsign: true, recoveryCode: 'NOPE' },
    { auth: reg.auth },
  );
  assert.equal(wrong.status, 403);
  const ok = await h.json(
    'POST',
    '/api/lb/v1/me/privacy',
    { hideCallsign: true, recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(ok.status, 200);
  assert.equal(ok.body.hideCallsign, true);
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.body.hideCallsign, true);
  const after = await dbFirst<{ epoch: number }>(
    h.db,
    'SELECT epoch FROM cache_epoch WHERE id = 1',
  );
  assert.ok((after?.epoch ?? 0) > (before?.epoch ?? 0));
  const audit = await dbFirst<{ action: string }>(
    h.db,
    `SELECT action FROM admin_audit WHERE action = 'hide_callsign' LIMIT 1`,
  );
  assert.ok(audit);
  assert.ok(
    h.external.securityLog.events.some(
      (e) => e.type === 'hide_callsign' && e.state === 'hidden',
    ),
  );
});

test('hide/unhide require recovery code, recompute boards and update epoch', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000 - 3_600_000;
  const reg = await h.register('JA1ABC');
  const runIds: string[] = [];
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    runIds.push(
      await insertRunRow(h, {
        playerId: reg.body.playerId,
        boardKey,
        verifiedScore: 70 + r,
        verifiedQsoCount: 4,
        startedAt: endedAt - 1_800_000,
        endedAt,
      }),
    );
  }
  await recomputeRun(h, reg.body.playerId, boardKey, base + 2000);
  const targetRun = runIds[2]!; // highest score 72
  const wrong = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${targetRun}/hide`,
    { recoveryCode: 'WRONG' },
    { auth: reg.auth },
  );
  assert.equal(wrong.status, 403);
  let run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    targetRun,
  );
  assert.equal(run?.visibility, 'public');

  const epochBefore = (
    await dbFirst<{ epoch: number }>(
      h.db,
      'SELECT epoch FROM cache_epoch WHERE id = 1',
    )
  )?.epoch;
  const hide = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${targetRun}/hide`,
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(hide.status, 200);
  assert.equal(hide.body.visibility, 'hidden');
  run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    targetRun,
  );
  assert.equal(run?.visibility, 'hidden');
  assert.equal(run?.hidden_by, 'self');
  assert.ok(run?.hidden_at);
  assert.equal(run?.status, 'verified', 'verdict unaffected by hide');
  let board = await dbFirst<Record<string, any>>(
    h.db,
    `SELECT * FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(board?.run_count, 2);
  assert.equal(board?.top1, 71);
  assert.equal(board?.top2, 70);
  assert.equal(board?.top3, null);
  assert.equal(board?.best_run_id, runIds[1]);
  assert.ok(
    (await dbFirst<{ epoch: number }>(
      h.db,
      'SELECT epoch FROM cache_epoch WHERE id = 1',
    ))!.epoch > (epochBefore ?? 0),
  );
  assert.ok(
    h.external.securityLog.events.some(
      (e) => e.type === 'run_hide' && e.phase === 'committed',
    ),
  );
  // Hide is idempotent.
  const hideAgain = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${targetRun}/hide`,
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(hideAgain.status, 200);
  // Non-owner / unknown -> uniform 404.
  const other = await registerWithConsent(h, 'JA2ABC');
  const notMine = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${targetRun}/hide`,
    { recoveryCode: other.body.recoveryCode },
    { auth: other.auth },
  );
  assert.equal(notMine.status, 404);
  // Unhide restores eligibility and recomputes.
  const unhide = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${targetRun}/unhide`,
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(unhide.status, 200);
  assert.equal(unhide.body.visibility, 'public');
  board = await dbFirst<Record<string, any>>(
    h.db,
    `SELECT * FROM player_board_scores WHERE player_id = ? AND window_key = 'all'`,
    reg.body.playerId,
  );
  assert.equal(board?.run_count, 3);
  assert.equal(board?.top1, 72);
});

test('deletion request: pending matrix, auth cancel, unauthenticated reauth cancel and uniform failures', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000 - 3_600_000;
  const reg = await registerWithConsent(h, 'JA1ABC');
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    await insertRunRow(h, {
      playerId: reg.body.playerId,
      boardKey,
      verifiedScore: 70 + r,
      verifiedQsoCount: 4,
      startedAt: endedAt - 1_800_000,
      endedAt,
    });
  }
  await recomputeRun(h, reg.body.playerId, boardKey, base + 2000);
  // Missing/wrong recovery code rejected.
  const noCode = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    {},
    { auth: reg.auth },
  );
  assert.equal(noCode.status, 400);
  const wrongCode = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: 'WRONGCODE1234567' },
    { auth: reg.auth },
  );
  assert.equal(wrongCode.status, 403);

  const del = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(del.status, 202);
  assert.equal(del.body.status, 'pending_deletion');
  assert.equal(del.body.purgeAfter, h.clock.now() + 7 * 86_400_000);
  const player = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    reg.body.playerId,
  );
  assert.equal(player?.status, 'pending_deletion');
  // Boards immediately removed from public.
  const publicBoard = await h.json('GET', QUERY_ALL);
  assert.equal(publicBoard.body.total, 0);
  // Pending period: /me works, everything else returns 403 account_pending_deletion.
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.status, 200);
  for (const [method, path, body] of [
    ['POST', '/api/lb/v1/tickets', { issueAttemptId: randomHex(32) }],
    ['POST', '/api/lb/v1/me/token/rotate', {}],
    ['POST', '/api/lb/v1/me/token/revoke', {}],
    [
      'POST',
      '/api/lb/v1/me/privacy',
      { hideCallsign: true, recoveryCode: reg.body.recoveryCode },
    ],
    ['POST', '/api/lb/v1/me/consent', { consentVersion: '2026-12-15' }],
    [
      'GET',
      '/api/lb/v1/leaderboards/mine?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1&window=all',
      undefined,
    ],
  ] as Array<[string, string, unknown]>) {
    const res = await h.json(method, path, body, { auth: reg.auth });
    assert.equal(res.status, 403, `${method} ${path}`);
    assert.equal(res.body.code, 'account_pending_deletion');
  }
  // Idempotent repeated delete request returns same purgeAfter.
  const delAgain = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(delAgain.status, 202);
  assert.equal(delAgain.body.purgeAfter, del.body.purgeAfter);
  // Cancel via authenticated session + recovery code.
  const cancel = await h.json(
    'POST',
    '/api/lb/v1/me/delete/cancel',
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(cancel.status, 200);
  assert.equal(cancel.body.status, 'active');
  const restored = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM players WHERE id = ?',
    reg.body.playerId,
  );
  assert.equal(restored?.status, 'active');
  assert.equal(restored?.delete_requested_at, null);
  assert.equal(restored?.purge_after, null);
  // Public board restored immediately.
  const publicAfter = await h.json('GET', QUERY_ALL);
  assert.equal(publicAfter.body.total, 1);

  // Pending again, then invalidate token and cancel via playerId+recoveryCode path.
  await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  await dbRun(
    h.db,
    'UPDATE players SET token_expires_at = 0 WHERE id = ?',
    reg.body.playerId,
  );
  // Uniform failure for nonexistent player and wrong code.
  const nonexistent = await h.json('POST', '/api/lb/v1/me/delete/cancel', {
    playerId: 'pl_00000000000000000000000000000000',
    recoveryCode: 'AAAAAAAAAAAAAAAA',
  });
  assert.equal(nonexistent.status, 403);
  assert.equal(nonexistent.body.code, 'invalid_credentials');
  const wrongReauth = await h.json('POST', '/api/lb/v1/me/delete/cancel', {
    playerId: reg.body.playerId,
    recoveryCode: 'WRONGCODE1234567',
  });
  assert.equal(wrongReauth.status, 403);
  assert.equal(wrongReauth.body.code, 'invalid_credentials');
  assert.equal(wrongReauth.body.code, nonexistent.body.code);
  const reauth = await h.json('POST', '/api/lb/v1/me/delete/cancel', {
    playerId: reg.body.playerId,
    recoveryCode: reg.body.recoveryCode,
  });
  assert.equal(reauth.status, 200);
  assert.equal(reauth.body.status, 'active');
  assert.equal(reauth.body.token, undefined);
  assert.equal(reauth.response.headers.get('set-cookie'), null);
  // Reauth path did not issue a session.
  const meAfter = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(meAfter.status, 401);
});

test('security log protocol for state changes: intent failure blocks change; committed failure repairs and returns 503', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = 1_767_225_600_000 - 3_600_000;
  const reg = await h.register('JA1ABC');
  const runId = await insertRunRow(h, {
    playerId: reg.body.playerId,
    boardKey,
    verifiedScore: 70,
    verifiedQsoCount: 4,
    startedAt: base - 1_800_000,
    endedAt: base,
  });
  // Intent failure -> 503, visibility unchanged.
  h.external.securityLog.faults.failNextAppend = 1;
  const intentFail = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${runId}/hide`,
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(intentFail.status, 503);
  assert.equal(intentFail.body.code, 'not_committed');
  let run = await dbFirst<{ visibility: string }>(
    h.db,
    'SELECT visibility FROM runs WHERE id = ?',
    runId,
  );
  assert.equal(run?.visibility, 'public');

  // Committed append failure -> 503 not_committed, D1 already hidden, repair queued.
  const originalAppend = h.external.securityLog.append.bind(
    h.external.securityLog,
  );
  h.external.securityLog.append = async (event) => {
    if (event.phase === 'committed')
      throw new Error('injected committed failure');
    return originalAppend(event);
  };
  const committedFail = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${runId}/hide`,
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  h.external.securityLog.append = originalAppend;
  assert.equal(committedFail.status, 503);
  assert.equal(committedFail.body.code, 'not_committed');
  run = await dbFirst<{ visibility: string }>(
    h.db,
    'SELECT visibility FROM runs WHERE id = ?',
    runId,
  );
  assert.equal(run?.visibility, 'hidden');
  const repair = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM security_log_repair',
  );
  assert.equal(repair?.cnt, 1);
});

test('purge job cleans every store idempotently, keeps tombstones/ledgers and sanitizes audit', async () => {
  const h = await createTestHarness();
  const f = await setupPlayerWithTicket(h, 'JA1ABC', { poolCount: 1 });
  const submit = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(submit.status, 200, JSON.stringify(submit.body));
  const run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  const detailKey = run?.detail_key as string;
  assert.ok(detailKey);
  // Add extra rows tied to the player to verify purge coverage.
  await dbRun(
    h.db,
    `INSERT INTO submission_rejections (run_id, ticket_id, reason, attempts, created_at)
     VALUES (?, ?, 'malformed_attempts_exceeded', 3, ?)`,
    `run_${randomHex(32)}`,
    f.ticket.ticketId,
    h.clock.now(),
  );
  const claimId = `clm_${randomHex(32)}`;
  await dbRun(
    h.db,
    `INSERT INTO callsign_claims (
       id, claimant_player_id, target_callsign, target_name_norm, evidence_ref, status,
       claimant_binding_version, created_at, updated_at
     ) VALUES (?, ?, 'JA9ZZZ', 'JA9ZZZ', 'evidence-ref', 'pending', 1, ?, ?)`,
    claimId,
    f.playerId,
    h.clock.now(),
    h.clock.now(),
  );
  await dbRun(
    h.db,
    `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
     VALUES (?, 'admin-a', 'review', ?, ?, ?, 'note', NULL, ?)`,
    `aud_${randomHex(32)}`,
    f.playerId,
    JSON.stringify({
      stationCallsign: 'JA1ABC',
      displayName: 'JA1ABC',
      note: 'keep',
    }),
    JSON.stringify({ stationCallsign: 'JA1ABC', displayName: 'JA1ABC' }),
    h.clock.now(),
  );
  await dbRun(
    h.db,
    `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
     VALUES (?, 'system', 'other', 'someone-else', '{"note":"untouched"}', NULL, NULL, NULL, ?)`,
    `aud_${randomHex(32)}`,
    h.clock.now(),
  );
  // Request deletion and advance past the 7-day grace period.
  const del = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: f.recoveryCode },
    { auth: f.auth },
  );
  assert.equal(del.status, 202);
  const purgeAfter = del.body.purgeAfter as number;
  const issuedPackHash = f.ticket.packHash as string;
  h.clock.set(purgeAfter + 1);

  // Simulate R2 detail delete failure first: player stays pending for retry.
  h.buckets.details.faults.failNextDelete = true;
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
  const stillThere = await dbFirst<{ id: string }>(
    h.db,
    'SELECT id FROM players WHERE id = ?',
    f.playerId,
  );
  assert.ok(stillThere, 'player retained for retry when R2 delete fails');

  // Retry purge via scheduled handler succeeds.
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
  assert.equal(
    await dbFirst(h.db, 'SELECT id FROM players WHERE id = ?', f.playerId),
    null,
  );
  for (const table of [
    'tickets',
    'runs',
    'submission_rejections',
    'player_board_scores',
    'player_quota_high_water',
    'ledger_issued_attempts',
    'callsign_claims',
    'settlement_outbox',
  ]) {
    const row = await dbFirst<{ cnt: number }>(
      h.db,
      `SELECT COUNT(*) AS cnt FROM ${table}`,
    );
    assert.equal(row?.cnt, 0, `${table} should be purged`);
  }
  // ledger_issued_packs is retained permanently; seed_pool pack stays issued.
  const packProj = await dbFirst<{ pack_hash: string }>(
    h.db,
    'SELECT pack_hash FROM ledger_issued_packs WHERE pack_hash = ?',
    issuedPackHash,
  );
  assert.ok(packProj);
  const pool = await dbFirst<{ status: string }>(
    h.db,
    'SELECT status FROM seed_pool WHERE pack_hash = ?',
    issuedPackHash,
  );
  assert.equal(pool?.status, 'issued');
  // R2 detail removed.
  assert.equal(await h.buckets.details.head(detailKey), null);
  // Tombstone created (HMAC only) with 90-day expiry.
  const cfg = await configOf(h);
  const tomb = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM deleted_callsigns WHERE name_hmac = ?',
    await callsignTombstoneHmac(cfg, 'JA1ABC'),
  );
  assert.ok(tomb);
  assert.equal(tomb?.source, 'delete');
  assert.equal(JSON.stringify(tomb).includes('JA1ABC'), false);
  // admin_audit sanitized: no callsign/displayName plaintext, note preserved.
  const audits = await dbAll<Record<string, any>>(
    h.db,
    'SELECT * FROM admin_audit',
  );
  const playerAudit = audits.find(
    (a) => a.target === f.playerId && a.action === 'review',
  );
  assert.ok(playerAudit);
  assert.equal(String(playerAudit?.before_json).includes('JA1ABC'), false);
  assert.equal(String(playerAudit?.after_json).includes('JA1ABC'), false);
  assert.ok(String(playerAudit?.before_json).includes('[redacted]'));
  const untouched = audits.find((a) => a.target === 'someone-else');
  assert.equal(untouched?.before_json, '{"note":"untouched"}');
  // Purge audit + security log event exist.
  const purgeAudit = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM admin_audit WHERE action = 'purge'`,
  );
  assert.equal(purgeAudit?.cnt, 1);
  assert.ok(
    h.external.securityLog.events.some(
      (e) => e.type === 'purge' && e.phase === 'committed',
    ),
  );
  // External ledgers remain append-only (issue ledger and settlement log intact).
  assert.equal((await h.external.issueLedger.list()).length, 1);
  assert.equal((await h.external.settlementLog.list()).length, 1);

  // Second scheduled run is a no-op (no new errors, no duplicate purge audit).
  const beforeEvents = h.external.securityLog.events.length;
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
  const purgeAudit2 = await dbFirst<{ cnt: number }>(
    h.db,
    `SELECT COUNT(*) AS cnt FROM admin_audit WHERE action = 'purge'`,
  );
  assert.equal(purgeAudit2?.cnt, 1);
  assert.equal(h.external.securityLog.events.length, beforeEvents);
});

test('tombstones expire after 90 days and allow registration again', async () => {
  const h = await createTestHarness();
  const cfg = await configOf(h);
  const reg = await registerWithConsent(h, 'JA1ABC');
  const del = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: reg.body.recoveryCode },
    { auth: reg.auth },
  );
  assert.equal(del.status, 202);
  h.clock.set(del.body.purgeAfter + 1);
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
  // Tombstone active -> blocked.
  const blocked = await h.register('JA1ABC', { ip: '203.0.113.99' });
  assert.equal(blocked.status, 409);
  // Advance beyond 90d tombstone retention -> cleanup + registration allowed.
  h.clock.advance(90 * 86_400_000 + 1);
  await h.worker.scheduled?.(
    { scheduledTime: h.clock.now(), cron: '0 * * * *' },
    h.env,
    { waitUntil: () => {}, passThroughOnException: () => {} },
  );
  const tomb = await dbFirst<{ name_hmac: string }>(
    h.db,
    'SELECT * FROM deleted_callsigns WHERE name_hmac = ?',
    await callsignTombstoneHmac(cfg, 'JA1ABC'),
  );
  assert.equal(tomb, null);
  const allowed = await h.register('JA1ABC', { ip: '203.0.113.100' });
  assert.equal(allowed.status, 201, JSON.stringify(allowed.body));
});
