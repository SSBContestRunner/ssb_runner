import assert from 'node:assert/strict';
import test from 'node:test';
import { solvePoW } from '../src/identity/pow.ts';
import { sha256Hex } from '../src/protocol/crypto.ts';
import { createTestHarness } from './harness/harness.ts';

test('web register issues HttpOnly cookie only and never returns token in body', async () => {
  const h = await createTestHarness({ hostMode: 'web' });
  const reg = await h.register('JA1ABC');
  assert.equal(reg.status, 201);
  assert.equal(reg.body.token, undefined);
  assert.match(reg.body.playerId, /^pl_[0-9a-f]{32}$/);
  assert.match(reg.body.publicId, /^pb_[0-9a-f]{32}$/);
  assert.notEqual(reg.body.playerId, reg.body.publicId);
  assert.match(reg.body.recoveryCode, /^[A-Z2-7]{16}$/);
  assert.ok(reg.auth.session);
  assert.ok(reg.auth.csrf);
  const setCookies = reg.rawResponse.headers.getSetCookie();
  const sessionCookie = setCookies.find((c) =>
    c.startsWith('__Host-lb_session='),
  );
  assert.ok(sessionCookie);
  assert.match(sessionCookie ?? '', /HttpOnly/);
  assert.match(sessionCookie ?? '', /Secure/);
  assert.match(sessionCookie ?? '', /SameSite=Strict/);
  assert.match(sessionCookie ?? '', /Path=\//);
  assert.equal(/Domain=/i.test(sessionCookie ?? ''), false);
  const csrfCookie = setCookies.find((c) => c.startsWith('lb_csrf='));
  assert.ok(csrfCookie);
  assert.equal(/HttpOnly/i.test(csrfCookie ?? ''), false);

  // DB stores only hashes, never plaintext secrets.
  const row = await h.db
    .prepare('SELECT * FROM players WHERE id = ?')
    .bind(reg.body.playerId)
    .first<Record<string, unknown>>();
  assert.ok(row);
  assert.equal(row?.callsign_verified, 0);
  assert.equal(row?.station_callsign, 'JA1ABC');
  assert.equal(row?.station_continent, 'AS');
  assert.notEqual(row?.token_hash, reg.auth.session);
  assert.equal(row?.token_hash, await sha256Hex(reg.auth.session ?? ''));
  assert.notEqual(row?.recovery_hash, reg.body.recoveryCode);
  assert.equal(row?.recovery_hash, await sha256Hex(reg.body.recoveryCode));
  const dumped = JSON.stringify(row);
  assert.equal(dumped.includes(reg.body.recoveryCode), false);
  assert.equal(dumped.includes(reg.auth.session ?? '__none__'), false);

  // /me whitelist fields; never playerId/token/recovery code.
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.status, 200);
  assert.equal(me.response.headers.get('cache-control'), 'no-store');
  assert.equal(me.body.playerId, undefined);
  assert.equal(me.body.token, undefined);
  assert.equal(me.body.recoveryCode, undefined);
  assert.equal(me.body.publicId, reg.body.publicId);
  assert.equal(me.body.stationCallsign, 'JA1ABC');
  assert.equal(me.body.callsignVerified, false);
  assert.equal(me.body.consentVersion, null);
  assert.deepEqual(Object.keys(me.body.quota).sort(), [
    'limit',
    'remaining',
    'resetsAt',
    'used',
  ]);
  assert.equal(me.body.quota.limit, 1);
  assert.equal(me.body.currentTicket, null);
});

test('desktop host returns Bearer token in body and rejects cookies', async () => {
  const h = await createTestHarness({ hostMode: 'desktop' });
  const reg = await h.register('JA1ABC');
  assert.equal(reg.status, 201);
  assert.match(reg.body.token, /^[A-Za-z0-9_-]{40,}$/);
  assert.equal(reg.rawResponse.headers.getSetCookie().length, 0);
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.status, 200);
  // Cookie-only auth is rejected in desktop host mode.
  const viaCookie = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: { session: reg.body.token, csrf: 'x'.repeat(32) },
  });
  assert.equal(viaCookie.status, 401);
});

test('registration rejects duplicate callsign, tombstones and invalid PoW', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  assert.equal(reg.status, 201);
  const dup = await h.register('ja1abc');
  assert.equal(dup.status, 409);
  assert.equal(dup.body.code, 'callsign_taken');
  const invalid = await h.register('JA1!');
  assert.equal(invalid.status, 400);
  assert.equal(invalid.body.code, 'invalid_callsign');

  // Tombstone blocks registration.
  const { parseConfig } = await import('../src/config.ts');
  const cfg = parseConfig(h.env as unknown as Record<string, unknown>);
  assert.equal(cfg.ok, true);
  if (!cfg.ok) return;
  const tomb = await import('../src/lifecycle/callsign.ts').then((m) =>
    m.callsignTombstoneHmac(cfg.config, 'JA2XYZ'),
  );
  await h.db
    .prepare(
      `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
       VALUES (?, 1, 'delete', ?, ?)`,
    )
    .bind(tomb, h.clock.now(), h.clock.now() + 86_400_000)
    .run();
  const blocked = await h.register('JA2XYZ');
  assert.equal(blocked.status, 409);

  // Missing/wrong PoW nonce fails; binding to another IP fails.
  const challenge = await h.json('POST', '/api/lb/v1/players/challenge', {
    purpose: 'standard',
  });
  assert.equal(challenge.status, 200);
  const bad = await h.json('POST', '/api/lb/v1/players', {
    callsign: 'JA3ABC',
    challenge: challenge.body.challenge,
    powNonce: 'abc',
  });
  assert.equal(bad.status, 400);
  assert.equal(bad.body.code, 'pow_invalid');
  const otherIp = await h.json(
    'POST',
    '/api/lb/v1/players',
    {
      callsign: 'JA3ABC',
      challenge: challenge.body.challenge,
      powNonce: await solvePoW(
        challenge.body.challenge,
        challenge.body.difficultyBits,
      ),
    },
    { ip: '198.51.100.77' },
  );
  assert.equal(otherIp.status, 400);
  assert.equal(otherIp.body.code, 'pow_invalid');

  // Expired challenge fails.
  const h2 = await createTestHarness({ difficultyBits: 4 });
  const ch2 = await h2.json('POST', '/api/lb/v1/players/challenge', {});
  const nonce2 = await solvePoW(ch2.body.challenge, ch2.body.difficultyBits);
  h2.clock.advance(400_000);
  const expired = await h2.json('POST', '/api/lb/v1/players', {
    callsign: 'JA3ABC',
    challenge: ch2.body.challenge,
    powNonce: nonce2,
  });
  assert.equal(expired.status, 400);
  assert.equal(expired.body.code, 'pow_expired');
});

test('registration budget is atomic and blocks creation when exhausted', async () => {
  const h = await createTestHarness({ vars: { REGISTER_DAILY_BUDGET: '2' } });
  const a = await h.register('JA1ABC');
  assert.equal(a.status, 201);
  const b = await h.register('JA2ABC');
  assert.equal(b.status, 201);
  const c = await h.register('JA3ABC');
  assert.equal(c.status, 429);
  assert.equal(c.body.code, 'budget_exhausted');
  assert.ok(c.body.retryAfter > 0);
  const count = await h.db
    .prepare('SELECT COUNT(*) AS cnt FROM players')
    .first<{ cnt: number }>();
  assert.equal(count?.cnt, 2);
});

test('turnstile verifier is enforced when required in web mode', async () => {
  let accept = false;
  const h = await createTestHarness({
    vars: { TURNSTILE_REQUIRED: 'true' },
    turnstile: { verify: async () => accept },
  });
  const failed = await h.register('JA1ABC', { turnstileToken: 'token' });
  assert.equal(failed.status, 400);
  assert.equal(failed.body.code, 'turnstile_failed');
  accept = true;
  const ok = await h.register('JA1ABC', { turnstileToken: 'token' });
  assert.equal(ok.status, 201);
});

test('token rotate/revoke/recover invalidate old credentials and old tokens fail', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  const oldSession = reg.auth.session;
  // Rotate: cookie mode only Set-Cookie, old session invalid.
  const rotated = await h.json(
    'POST',
    '/api/lb/v1/me/token/rotate',
    {},
    { auth: reg.auth },
  );
  assert.equal(rotated.status, 200);
  assert.equal(rotated.body.token, undefined);
  const newAuth = h.extractCookies(rotated.response);
  assert.ok(newAuth.session && newAuth.session !== oldSession);
  assert.equal(rotated.body.tokenExpiresAt > h.clock.now(), true);
  const oldMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(oldMe.status, 401);
  const newMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: {
      session: newAuth.session,
      csrf: newAuth.csrf ?? reg.auth.csrf,
    },
  });
  assert.equal(newMe.status, 200);

  // Revoke invalidates current token.
  const revoke = await h.json(
    'POST',
    '/api/lb/v1/me/token/revoke',
    {},
    {
      auth: { session: newAuth.session, csrf: newAuth.csrf ?? reg.auth.csrf },
    },
  );
  assert.equal(revoke.status, 200);
  assert.equal(revoke.body.revoked, true);
  const afterRevoke = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: { session: newAuth.session, csrf: newAuth.csrf ?? reg.auth.csrf },
  });
  assert.equal(afterRevoke.status, 401);

  // Recover with old recovery code -> new code, old token invalid, old code invalid.
  const rec = await h.json('POST', '/api/lb/v1/me/token/recover', {
    playerId: reg.body.playerId,
    recoveryCode: reg.body.recoveryCode,
  });
  assert.equal(rec.status, 200);
  assert.equal(rec.body.playerId, reg.body.playerId);
  assert.equal(rec.body.publicId, reg.body.publicId);
  assert.notEqual(rec.body.recoveryCode, reg.body.recoveryCode);
  assert.equal(rec.body.token, undefined);
  const recAuth = h.extractCookies(rec.response);
  assert.ok(recAuth.session);
  const reuseOldCode = await h.json('POST', '/api/lb/v1/me/token/recover', {
    playerId: reg.body.playerId,
    recoveryCode: reg.body.recoveryCode,
  });
  assert.equal(reuseOldCode.status, 403);
  assert.equal(reuseOldCode.body.code, 'invalid_credentials');
  const unknownPlayer = await h.json('POST', '/api/lb/v1/me/token/recover', {
    playerId: 'pl_00000000000000000000000000000000',
    recoveryCode: 'AAAAAAAAAAAAAAAA',
  });
  assert.equal(unknownPlayer.status, 403);
  assert.equal(unknownPlayer.body.code, 'invalid_credentials');

  // Recovery-code rotate replaces recovery code and token via credential type.
  const recRotate = await h.json(
    'POST',
    '/api/lb/v1/me/recovery-code/rotate',
    { recoveryCode: rec.body.recoveryCode },
    { auth: recAuth },
  );
  assert.equal(recRotate.status, 200);
  assert.notEqual(recRotate.body.recoveryCode, rec.body.recoveryCode);
  const recRotateAuth = h.extractCookies(recRotate.response);
  assert.ok(recRotateAuth.session);
  const oldRecAuthMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: recAuth,
  });
  assert.equal(oldRecAuthMe.status, 401);
});

test('concurrent recover allows at most one winner and does not revoke winner credentials', async () => {
  const h = await createTestHarness({ hostMode: 'desktop' });
  const reg = await h.register('JA1ABC');
  const attempts = await Promise.all(
    Array.from({ length: 6 }, () =>
      h.json('POST', '/api/lb/v1/me/token/recover', {
        playerId: reg.body.playerId,
        recoveryCode: reg.body.recoveryCode,
      }),
    ),
  );
  const successes = attempts.filter((a) => a.status === 200);
  const failures = attempts.filter((a) => a.status === 403);
  assert.equal(successes.length, 1);
  assert.equal(failures.length, 5);
  const winner = successes[0];
  assert.ok(winner?.body.token);
  // Winner's token works; old token no longer does.
  const winnerMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: { token: winner?.body.token },
  });
  assert.equal(winnerMe.status, 200);
  const oldTokenMe = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(oldTokenMe.status, 401);
});

test('token expiry: absolute TTL and idle TTL enforced exactly', async () => {
  const h = await createTestHarness({ hostMode: 'desktop' });
  const reg = await h.register('JA1ABC');
  // Idle expiry 30 days from last_seen_at (no intermediate requests).
  h.clock.advance(30 * 86_400_000 - 1);
  const lastValid = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(lastValid.status, 200);
  // The successful request at -1ms refreshes last_seen_at (throttled write), so
  // inactivity expiry is measured from the latest seen time. Advance beyond the
  // absolute TTL window instead: with default 90d TTL this still passes; create a
  // fresh harness where the token has not been refreshed to assert exact idle expiry.
  const hIdle = await createTestHarness({ hostMode: 'desktop' });
  const regIdle = await hIdle.register('JA2ABC');
  hIdle.clock.advance(30 * 86_400_000 - 1);
  await hIdle.db
    .prepare('UPDATE players SET last_seen_at = ? WHERE id = ?')
    .bind(hIdle.clock.now() - (30 * 86_400_000 - 1), regIdle.body.playerId)
    .run();
  // last_seen_at = now - (30d - 1): still within idle window when not refreshed.
  assert.equal(
    (
      await hIdle.json('GET', '/api/lb/v1/me', undefined, {
        auth: regIdle.auth,
      })
    ).status,
    200,
  );
  await hIdle.db
    .prepare('UPDATE players SET last_seen_at = ? WHERE id = ?')
    .bind(hIdle.clock.now() - 30 * 86_400_000, regIdle.body.playerId)
    .run();
  assert.equal(
    (
      await hIdle.json('GET', '/api/lb/v1/me', undefined, {
        auth: regIdle.auth,
      })
    ).status,
    401,
  );

  const h2 = await createTestHarness({ hostMode: 'desktop' });
  h2.setVar('TOKEN_TTL_DAYS', '1');
  const reg2 = await h2.register('JA1ABC');
  h2.clock.advance(86_400_000 - 1);
  assert.equal(
    (await h2.json('GET', '/api/lb/v1/me', undefined, { auth: reg2.auth }))
      .status,
    200,
  );
  const fresh2 = await h2.register('JA2ABC');
  h2.clock.advance(86_400_000 - 1);
  assert.equal(
    (await h2.json('GET', '/api/lb/v1/me', undefined, { auth: fresh2.auth }))
      .status,
    200,
  );
  h2.clock.advance(2);
  assert.equal(
    (await h2.json('GET', '/api/lb/v1/me', undefined, { auth: fresh2.auth }))
      .status,
    401,
  );
});

test('security log protocol: intent failure blocks D1 change; D1 failure writes aborted; committed failure keeps delivered secret', async () => {
  const h = await createTestHarness({ hostMode: 'desktop' });
  const reg = await h.register('JA1ABC');
  // 1. Intent append failure -> no rotation, old token still works, 503.
  h.external.securityLog.faults.failNextAppend = 1;
  const intentFail = await h.json(
    'POST',
    '/api/lb/v1/me/token/rotate',
    {},
    { auth: reg.auth },
  );
  assert.equal(intentFail.status, 503);
  assert.equal(intentFail.body.code, 'not_committed');
  const dbAfterIntentFail = await h.db
    .prepare('SELECT token_version FROM players WHERE id = ?')
    .bind(reg.body.playerId)
    .first<{ token_version: number }>();
  assert.equal(dbAfterIntentFail?.token_version, 1);
  assert.equal(
    (await h.json('GET', '/api/lb/v1/me', undefined, { auth: reg.auth }))
      .status,
    200,
  );

  // 2. D1 explicit failure -> aborted event, old token intact, 503.
  h.db.faults.nextRunFail = 'before';
  const d1Fail = await h.json(
    'POST',
    '/api/lb/v1/me/token/rotate',
    {},
    { auth: reg.auth },
  );
  assert.equal(d1Fail.status, 503);
  const phases = h.external.securityLog.events.map(
    (e) => `${e.type}:${e.phase}`,
  );
  assert.ok(phases.includes('token_rotate:intent'));
  assert.ok(phases.includes('token_rotate:aborted'));
  assert.equal(phases.filter((p) => p === 'token_rotate:committed').length, 0);
  assert.equal(
    (await h.json('GET', '/api/lb/v1/me', undefined, { auth: reg.auth }))
      .status,
    200,
  );

  // 3. D1 success + committed append failure -> still 200 with new token (no secret loss).
  h.external.securityLog.faults.failNextAppend = 2; // fail intent? sequence: we want committed fail
  // First consume one failure for? Instead clear and use drop on committed via custom:
  h.external.securityLog.faults.failNextAppend = 0;
  // Append intent normally, then fail committed by injecting after intent using a wrapper.
  const originalAppend = h.external.securityLog.append.bind(
    h.external.securityLog,
  );
  let calls = 0;
  h.external.securityLog.append = async (event) => {
    calls += 1;
    if (event.phase === 'committed')
      throw new Error('injected committed failure');
    return originalAppend(event);
  };
  const rotate = await h.json(
    'POST',
    '/api/lb/v1/me/token/rotate',
    {},
    { auth: reg.auth },
  );
  h.external.securityLog.append = originalAppend;
  assert.equal(calls >= 2, true);
  assert.equal(rotate.status, 200);
  assert.match(rotate.body.token, /^[A-Za-z0-9_-]{40,}$/);
  // New token works and old token fails.
  assert.equal(
    (
      await h.json('GET', '/api/lb/v1/me', undefined, {
        auth: { token: rotate.body.token },
      })
    ).status,
    200,
  );
  assert.equal(
    (await h.json('GET', '/api/lb/v1/me', undefined, { auth: reg.auth }))
      .status,
    401,
  );
  const repair = await h.db
    .prepare('SELECT COUNT(*) AS cnt FROM security_log_repair')
    .first<{ cnt: number }>();
  assert.equal(repair?.cnt, 1);
  // Security log never contains raw token/recovery code/hash.
  const logText = JSON.stringify(h.external.securityLog.events);
  assert.equal(logText.includes(rotate.body.token), false);
  assert.equal(logText.includes(reg.body.recoveryCode), false);
});

test('consent accepts only current version, writes once and keeps consentedAt', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  const wrong = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2020-01-01' },
    { auth: reg.auth },
  );
  assert.equal(wrong.status, 400);
  assert.equal(wrong.body.code, 'unsupported_consent_version');
  const first = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  assert.equal(first.status, 200);
  const firstAt = first.body.consentedAt;
  h.clock.advance(50_000);
  const again = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  assert.equal(again.status, 200);
  assert.equal(again.body.consentedAt, firstAt);
  const me = await h.json('GET', '/api/lb/v1/me', undefined, {
    auth: reg.auth,
  });
  assert.equal(me.body.consentVersion, '2026-12-15');
  assert.equal(me.body.consentedAt, firstAt);
});

test('claim-only registration creates unbound account that cannot issue tickets', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC', { purpose: 'claim' });
  assert.equal(reg.status, 201);
  const row = await h.db
    .prepare('SELECT * FROM players WHERE id = ?')
    .bind(reg.body.playerId)
    .first<Record<string, unknown>>();
  assert.equal(row?.claim_only, 1);
  assert.equal(row?.station_callsign, null);
  assert.equal(row?.name_norm, null);
  await h.consent(reg.auth);
  const issued = await h.issueTicket(reg.auth);
  assert.equal(issued.status, 403);
  assert.equal(issued.body.code, 'claim_only_account');
});
