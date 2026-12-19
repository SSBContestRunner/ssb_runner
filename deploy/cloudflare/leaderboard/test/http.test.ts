import assert from 'node:assert/strict';
import test from 'node:test';
import { parseConfig } from '../src/config.ts';
import { createTestHarness, TEST_SERVER_SECRET } from './harness/harness.ts';

test('responses carry security headers and problem+json errors', async () => {
  const h = await createTestHarness();
  const res = await h.request('GET', '/api/lb/v1/me');
  assert.equal(res.status, 401);
  assert.equal(
    res.headers.get('content-type'),
    'application/problem+json; charset=utf-8',
  );
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.equal(res.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(res.headers.get('referrer-policy'), 'no-referrer');
  const body = (await res.json()) as Record<string, unknown>;
  assert.equal(body.type, 'https://ssbrunner.com/lb/problems/unauthorized');
  assert.equal(body.code, 'unauthorized');
  assert.equal(body.status, 401);
  assert.equal(typeof body.title, 'string');
  // No stack, SQL or internal details leaked.
  assert.equal(JSON.stringify(body).includes('SELECT'), false);
});

test('CORS allows only exact whitelisted origin with credentials in web mode', async () => {
  const h = await createTestHarness();
  const preflight = await h.request('OPTIONS', '/api/lb/v1/me', {
    origin: 'https://app.ssbrunner.com',
    headers: {
      'access-control-request-method': 'POST',
      'access-control-request-headers': 'content-type,x-csrf-token',
    },
  });
  assert.equal(preflight.status, 204);
  assert.equal(
    preflight.headers.get('access-control-allow-origin'),
    'https://app.ssbrunner.com',
  );
  assert.equal(
    preflight.headers.get('access-control-allow-credentials'),
    'true',
  );

  const evil = await h.request('OPTIONS', '/api/lb/v1/me', {
    origin: 'https://evil.example',
  });
  assert.equal(evil.status, 403);
  assert.equal(evil.headers.get('access-control-allow-origin'), null);

  const normal = await h.request('GET', '/api/lb/v1/me', {
    origin: 'https://evil.example',
  });
  assert.equal(normal.headers.get('access-control-allow-origin'), null);
});

test('cookie mode writes require exact Origin and double-submit CSRF', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  assert.equal(reg.status, 201);
  assert.deepEqual(reg.body.token, undefined);
  assert.ok(reg.auth.session);
  assert.ok(reg.auth.csrf);

  // Missing CSRF header -> 403 with no state change.
  const noCsrf = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    {
      auth: { session: reg.auth.session },
      headers: { 'x-csrf-token': '' },
    },
  );
  assert.equal(noCsrf.status, 403);
  assert.equal(noCsrf.body.code, 'csrf_failed');

  // Wrong Origin -> 403 invalid_origin.
  const badOrigin = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth, origin: 'https://evil.example' },
  );
  assert.equal(badOrigin.status, 403);
  assert.equal(badOrigin.body.code, 'invalid_origin');

  // Mismatched CSRF token -> 403.
  const mismatch = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    {
      auth: { session: reg.auth.session, csrf: reg.auth.csrf },
      headers: { 'x-csrf-token': 'wrong-csrf-token-value-1234567890' },
    },
  );
  assert.equal(mismatch.status, 403);
  assert.equal(mismatch.body.code, 'csrf_failed');
  const player = await h.db
    .prepare('SELECT consent_version FROM players WHERE id = ?')
    .bind(reg.body.playerId)
    .first<{ consent_version: string | null }>();
  assert.equal(player?.consent_version, null);

  // Correct Origin + CSRF succeeds.
  const ok = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  assert.equal(ok.status, 200);
});

test('body limits: content-length required, chunked/encoding rejected, size before parse', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  // Missing content-length -> 400.
  const missing = await h.json(
    'POST',
    '/api/lb/v1/players/challenge',
    {},
    { contentLength: null },
  );
  assert.equal(missing.status, 400);
  assert.equal(missing.body.code, 'malformed_payload');
  // Chunked -> 413 even with small body.
  const chunked = await h.json(
    'POST',
    '/api/lb/v1/players/challenge',
    { purpose: 'standard' },
    { headers: { 'transfer-encoding': 'chunked' } },
  );
  assert.equal(chunked.status, 413);
  assert.equal(chunked.body.code, 'payload_too_large');
  // Non-identity content-encoding -> 413.
  const encoded = await h.json(
    'POST',
    '/api/lb/v1/players/challenge',
    { purpose: 'standard' },
    { headers: { 'content-encoding': 'gzip' } },
  );
  assert.equal(encoded.status, 413);
  // Oversized content-length -> 413 before reading.
  const huge = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: 'x' },
    { auth: reg.auth, contentLength: 300_000 },
  );
  assert.equal(huge.status, 413);
  assert.equal(huge.body.code, 'payload_too_large');
  // Wrong content-type -> 415.
  const wrongType = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth, contentType: 'text/plain' },
  );
  assert.equal(wrongType.status, 415);
});

test('strict JSON rejects duplicate keys, floats, nulls and unknown fields', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA1ABC');
  await h.consent(reg.auth);
  const dup = await h.json('POST', '/api/lb/v1/me/consent', undefined, {
    auth: reg.auth,
    rawBody: '{"consentVersion":"2026-12-15","consentVersion":"2026-12-15"}',
  });
  assert.equal(dup.status, 400);
  const float = await h.json('POST', '/api/lb/v1/tickets', undefined, {
    auth: reg.auth,
    rawBody: '{"issueAttemptId":1.5}',
  });
  assert.equal(float.status, 400);
  const nullField = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: null },
    { auth: reg.auth },
  );
  assert.equal(nullField.status, 400);
  const unknown = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15', extra: true },
    { auth: reg.auth },
  );
  assert.equal(unknown.status, 400);
});

test('structured logs contain request metadata only (no bodies, tokens, codes or callsigns)', async () => {
  const h = await createTestHarness();
  const reg = await h.register('JA9XYZ');
  await h.consent(reg.auth);
  const token = reg.body.token ?? reg.auth.session;
  const logText = JSON.stringify(h.logs);
  assert.ok(h.logs.length >= 2);
  for (const entry of h.logs) {
    assert.match(entry.requestId, /^req_[0-9a-f]{32}$/);
    assert.equal(typeof entry.routeTemplate, 'string');
    assert.equal(typeof entry.status, 'number');
    assert.equal(typeof entry.durationMs, 'number');
  }
  assert.equal(logText.includes(reg.body.recoveryCode), false);
  assert.equal(logText.includes(token ?? '__none__'), false);
  assert.equal(logText.includes(reg.auth.csrf ?? '__none__'), false);
  assert.equal(logText.includes('JA9XYZ'), false);
  assert.equal(logText.includes('__Host-lb_session'), false);
});

test('config parsing fails closed for missing/invalid trust and secrets', () => {
  const base = {
    MANIFEST_TRUST: JSON.stringify({
      minManifestVersion: 1,
      versions: {
        '1': {
          keyId: 'k1',
          alg: 'Ed25519',
          publicKey: 'Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA',
          acceptExisting: true,
          issueNew: true,
        },
      },
    }),
    ISSUE_NEW_MANIFEST_VERSIONS: '[1]',
    MIN_MANIFEST_VERSION: '1',
    HOST_MODE: 'web',
    ALLOWED_ORIGINS: 'https://app.ssbrunner.com',
    LB_SERVER_SECRET: TEST_SERVER_SECRET,
  };
  assert.equal(parseConfig(base).ok, true);
  assert.equal(parseConfig({ ...base, MANIFEST_TRUST: undefined }).ok, false);
  assert.equal(
    parseConfig({ ...base, MIN_MANIFEST_VERSION: undefined }).ok,
    false,
  );
  assert.equal(parseConfig({ ...base, LB_SERVER_SECRET: 'short' }).ok, false);
  assert.equal(parseConfig({ ...base, MANIFEST_TRUST: '{not json' }).ok, false);
  // Unknown algorithm rejected.
  assert.equal(
    parseConfig({
      ...base,
      MANIFEST_TRUST: JSON.stringify({
        minManifestVersion: 1,
        versions: {
          '1': {
            keyId: 'k1',
            alg: 'RSA',
            publicKey: 'Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA',
          },
        },
      }),
    }).ok,
    false,
  );
  // Duplicate version keys in JSON rejected by strict parser.
  assert.equal(
    parseConfig({
      ...base,
      MANIFEST_TRUST:
        '{"minManifestVersion":1,"versions":{"1":{"keyId":"a","alg":"Ed25519","publicKey":"Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA"},"1":{"keyId":"b","alg":"Ed25519","publicKey":"Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA"}}}',
    }).ok,
    false,
  );
  // Desktop host must not allow browser origins.
  assert.equal(
    parseConfig({
      ...base,
      HOST_MODE: 'desktop',
      ALLOWED_ORIGINS: 'https://app.ssbrunner.com',
    }).ok,
    false,
  );
  // Missing trust makes the worker fail closed with 503.
});

test('worker fails closed when configuration is missing or invalid', async () => {
  const h = await createTestHarness();
  const original = h.env.MANIFEST_TRUST;
  h.env.MANIFEST_TRUST = '{broken';
  const res = await h.request('GET', '/api/lb/v1/leaderboards');
  assert.equal(res.status, 503);
  const body = (await res.json()) as Record<string, unknown>;
  assert.equal(body.code, 'service_unavailable');
  h.env.MANIFEST_TRUST = original;
  const health = await h.request('GET', '/api/lb/v1/health');
  assert.equal(health.status, 200);
  const healthBody = (await health.json()) as Record<string, unknown>;
  assert.deepEqual(Object.keys(healthBody).sort(), ['ok', 'readonly']);
});
