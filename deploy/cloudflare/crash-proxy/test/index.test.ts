import assert from 'node:assert/strict';
import test from 'node:test';

import {
  formatGitHubIssue,
  handleCrashRequest,
  sanitizeCodeBlockContent,
  validateCrashPayload,
  type CrashProxyEnv,
} from '../src/index.ts';

function validPayload(overrides: Record<string, unknown> = {}) {
  return {
    version: '0.3.0',
    build: '300009',
    platform: 'web',
    language: 'zhHans',
    caughtAt: '2026-12-06T00:00:00.000Z',
    errorType: 'StateError',
    message: 'AudioWorklet failed to initialize',
    stack: '#0 initAudio (audio.dart:42)\n#1 boot (main.dart:10)',
    log: 'INFO boot_trace ready',
    fingerprint: 'a1b2c3d4',
    description: 'Clicked Start Run',
    contact: '',
    ...overrides,
  };
}

function makeRequest(
  body: unknown,
  init: {
    method?: string;
    origin?: string | null;
    secFetchSite?: string | null;
    contentType?: string | null;
    ip?: string;
    rawBody?: string;
  } = {},
): Request {
  const headers = new Headers();
  if (init.origin !== null) {
    headers.set('origin', init.origin ?? 'https://app.ssbrunner.com');
  }
  if (init.secFetchSite !== null) {
    headers.set('sec-fetch-site', init.secFetchSite ?? 'same-origin');
  }
  if (init.contentType !== null) {
    headers.set('content-type', init.contentType ?? 'application/json');
  }
  if (init.ip) {
    headers.set('cf-connecting-ip', init.ip);
  }

  const method = init.method ?? 'POST';
  return new Request('https://app.ssbrunner.com/api/crash', {
    method,
    headers,
    body:
      method === 'POST'
        ? init.rawBody ?? JSON.stringify(body)
        : undefined,
  });
}

function baseEnv(overrides: Partial<CrashProxyEnv> = {}): CrashProxyEnv {
  return {
    GITHUB_TOKEN: 'ghp_test_secret_token',
    GITHUB_REPO: 'SSBContestRunner/ssb_runner',
    ALLOWED_ORIGINS: 'https://app.ssbrunner.com',
    ISSUE_LABELS: 'web-crash',
    INCLUDE_VERSION_LABEL: 'true',
    ...overrides,
  };
}

test('rejects non-POST methods with 405', async () => {
  const res = await handleCrashRequest(
    makeRequest(null, { method: 'GET' }),
    baseEnv(),
  );
  assert.equal(res.status, 405);
  assert.equal(res.headers.get('allow'), 'POST');
});

test('rejects forged origin or cross-site requests with 403', async () => {
  const badOrigin = await handleCrashRequest(
    makeRequest(validPayload(), { origin: 'https://evil.example' }),
    baseEnv(),
  );
  assert.equal(badOrigin.status, 403);

  const crossSite = await handleCrashRequest(
    makeRequest(validPayload(), { secFetchSite: 'cross-site' }),
    baseEnv(),
  );
  assert.equal(crossSite.status, 403);

  const missingSecFetch = await handleCrashRequest(
    makeRequest(validPayload(), { secFetchSite: null }),
    baseEnv(),
  );
  assert.equal(missingSecFetch.status, 403);
});

test('rejects non-JSON content type with 415', async () => {
  const res = await handleCrashRequest(
    makeRequest(validPayload(), { contentType: 'text/plain' }),
    baseEnv(),
  );
  assert.equal(res.status, 415);
});

test('rejects oversized payload (> 256 KB) with 413', async () => {
  const huge = JSON.stringify(validPayload({ log: 'x'.repeat(270 * 1024) }));
  const res = await handleCrashRequest(
    makeRequest(null, { rawBody: huge }),
    baseEnv(),
  );
  assert.equal(res.status, 413);
});

test('enforces rate limiter and returns 429', async () => {
  let calledKey = '';
  const limiter: RateLimit = {
    async limit({ key }) {
      calledKey = key;
      return { success: false };
    },
  };

  const res = await handleCrashRequest(
    makeRequest(validPayload(), { ip: '203.0.113.42' }),
    baseEnv({ CRASH_LIMIT_MINUTE: limiter }),
  );
  assert.equal(res.status, 429);
  assert.equal(res.headers.get('retry-after'), '60');
  // Rate-limit key must be hashed, never containing raw IP.
  assert.ok(calledKey.startsWith('ip:'));
  assert.ok(!calledKey.includes('203.0.113.42'));
});

test('drops unknown fields and sanitizes backticks and @mentions', () => {
  const parsed = validateCrashPayload(
    validPayload({
      extraSecret: 'should-be-dropped',
      description: 'Hi @team look ```\nmalicious\n```',
    }),
  );
  assert.equal(parsed.ok, true);
  if (!parsed.ok) return;

  assert.equal('extraSecret' in parsed.report, false);
  const issue = formatGitHubIssue(parsed.report, baseEnv());
  assert.deepEqual(issue.labels, ['web-crash', 'v0.3.0']);
  assert.ok(!issue.body.includes('@team'));
  assert.ok(issue.body.includes('@\u200bteam'));
  assert.ok(!issue.body.includes('should-be-dropped'));
  assert.equal(sanitizeCodeBlockContent('```js'), '`\u200b``js');
});

test('creates GitHub issue and writes KV dedup entry', async () => {
  const kvStore = new Map<string, string>();
  const kv = {
    async get(key: string) {
      return kvStore.get(key) ?? null;
    },
    async put(key: string, value: string) {
      kvStore.set(key, value);
    },
  } as unknown as KVNamespace;

  let capturedUrl = '';
  let capturedBody = '';
  const fakeFetch: typeof fetch = async (input, init) => {
    capturedUrl = String(input);
    capturedBody = String(init?.body ?? '');
    return new Response(
      JSON.stringify({
        html_url: 'https://github.com/SSBContestRunner/ssb_runner/issues/999',
      }),
      { status: 201, headers: { 'content-type': 'application/json' } },
    );
  };

  const res = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ CRASH_DEDUP_KV: kv }),
    fakeFetch,
  );
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), {
    duplicate: false,
    issueUrl: 'https://github.com/SSBContestRunner/ssb_runner/issues/999',
  });
  assert.equal(
    capturedUrl,
    'https://api.github.com/repos/SSBContestRunner/ssb_runner/issues',
  );
  assert.ok(capturedBody.includes('[web] StateError'));
  assert.equal(
    kvStore.get('fp:a1b2c3d4'),
    'https://github.com/SSBContestRunner/ssb_runner/issues/999',
  );

  // Second request with same fingerprint returns duplicate without calling GitHub.
  let secondFetchCalled = false;
  const dupRes = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ CRASH_DEDUP_KV: kv }),
    async () => {
      secondFetchCalled = true;
      return new Response('', { status: 500 });
    },
  );
  assert.equal(dupRes.status, 200);
  assert.equal(secondFetchCalled, false);
  assert.deepEqual(await dupRes.json(), {
    duplicate: true,
    issueUrl: 'https://github.com/SSBContestRunner/ssb_runner/issues/999',
  });
});

test('degrades gracefully when KV throws on read or write', async () => {
  const failingKv = {
    async get() {
      throw new Error('KV read quota');
    },
    async put() {
      throw new Error('KV write quota exceeded');
    },
  } as unknown as KVNamespace;

  const fakeFetch: typeof fetch = async () =>
    new Response(
      JSON.stringify({
        html_url: 'https://github.com/SSBContestRunner/ssb_runner/issues/1000',
      }),
      { status: 201, headers: { 'content-type': 'application/json' } },
    );

  const res = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ CRASH_DEDUP_KV: failingKv }),
    fakeFetch,
  );
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), {
    duplicate: false,
    issueUrl: 'https://github.com/SSBContestRunner/ssb_runner/issues/1000',
  });
});

test('returns 502 when GitHub API rejects or fails', async () => {
  const fakeFetch: typeof fetch = async () =>
    new Response('rate limit', { status: 403 });

  const res = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv(),
    fakeFetch,
  );
  assert.equal(res.status, 502);
});
