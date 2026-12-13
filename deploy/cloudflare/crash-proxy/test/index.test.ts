import assert from 'node:assert/strict';
import test from 'node:test';

import {
  type CrashProxyEnv,
  formatGitHubIssue,
  handleCrashRequest,
  sanitizeCodeBlockContent,
  validateCrashPayload,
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
    turnstileToken?: string | null;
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
  if (init.turnstileToken !== null) {
    headers.set(
      'x-turnstile-token',
      init.turnstileToken ?? 'valid_test_turnstile_token_1234567890',
    );
  }

  const method = init.method ?? 'POST';
  return new Request('https://app.ssbrunner.com/api/crash', {
    method,
    headers,
    body:
      method === 'POST' ? (init.rawBody ?? JSON.stringify(body)) : undefined,
  });
}

function baseEnv(overrides: Partial<CrashProxyEnv> = {}): CrashProxyEnv {
  return {
    GITHUB_TOKEN: 'ghp_test_secret_token',
    GITHUB_REPO: 'SSBContestRunner/ssb_runner',
    ALLOWED_ORIGINS: 'https://app.ssbrunner.com',
    ISSUE_LABELS: 'web-crash',
    INCLUDE_VERSION_LABEL: 'true',
    TURNSTILE_REQUIRED: 'true',
    TURNSTILE_SECRET: '0x4_test_turnstile_secret',
    TURNSTILE_ACTION: 'crash_report',
    TURNSTILE_HOSTNAMES: 'app.ssbrunner.com',
    ...overrides,
  };
}

function makeTurnstileOkResponse(
  overrides: Record<string, unknown> = {},
): Response {
  return new Response(
    JSON.stringify({
      success: true,
      action: 'crash_report',
      hostname: 'app.ssbrunner.com',
      ...overrides,
    }),
    { status: 200, headers: { 'content-type': 'application/json' } },
  );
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

test('normalizes whitespace and trailing slashes in allowed and request origins', async () => {
  const res = await handleCrashRequest(
    makeRequest(validPayload(), {
      origin: '  https://app.ssbrunner.com///  ',
    }),
    baseEnv({
      ALLOWED_ORIGINS:
        '  https://app.ssbrunner.com//  , https://nightly.ssbrunner.com/ ',
      TURNSTILE_REQUIRED: 'false',
    }),
    async () =>
      new Response(
        JSON.stringify({
          html_url:
            'https://github.com/SSBContestRunner/ssb_runner/issues/1003',
        }),
        { status: 201, headers: { 'content-type': 'application/json' } },
      ),
  );
  assert.equal(res.status, 201);
});

test('rejects slash-only or whitespace-only origin with 403', async () => {
  for (const origin of ['///', '/', '   ']) {
    const res = await handleCrashRequest(
      makeRequest(validPayload(), { origin }),
      baseEnv({
        ALLOWED_ORIGINS: '///,https://app.ssbrunner.com',
        TURNSTILE_REQUIRED: 'false',
      }),
    );
    assert.equal(
      res.status,
      403,
      `expected 403 for origin ${JSON.stringify(origin)}`,
    );
  }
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
  let siteverifyCalls = 0;
  let capturedSiteverifyParams: URLSearchParams | null = null;
  const fakeFetch: typeof fetch = async (input, init) => {
    const url = String(input);
    if (url.includes('turnstile/v0/siteverify')) {
      siteverifyCalls++;
      capturedSiteverifyParams = new URLSearchParams(String(init?.body ?? ''));
      return makeTurnstileOkResponse();
    }
    capturedUrl = url;
    capturedBody = String(init?.body ?? '');
    return new Response(
      JSON.stringify({
        html_url: 'https://github.com/SSBContestRunner/ssb_runner/issues/999',
      }),
      { status: 201, headers: { 'content-type': 'application/json' } },
    );
  };

  const res = await handleCrashRequest(
    makeRequest(validPayload(), { ip: '198.51.100.7' }),
    baseEnv({ CRASH_DEDUP_KV: kv }),
    fakeFetch,
  );
  assert.equal(res.status, 201);
  assert.equal(siteverifyCalls, 1);
  assert.equal(
    capturedSiteverifyParams?.get('secret'),
    '0x4_test_turnstile_secret',
  );
  assert.equal(
    capturedSiteverifyParams?.get('response'),
    'valid_test_turnstile_token_1234567890',
  );
  assert.equal(capturedSiteverifyParams?.get('remoteip'), '198.51.100.7');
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
  let secondGithubCalled = false;
  const dupRes = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ CRASH_DEDUP_KV: kv }),
    async (input) => {
      if (String(input).includes('turnstile/v0/siteverify')) {
        return makeTurnstileOkResponse();
      }
      secondGithubCalled = true;
      return new Response('', { status: 500 });
    },
  );
  assert.equal(dupRes.status, 200);
  assert.equal(secondGithubCalled, false);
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

  const fakeFetch: typeof fetch = async (input) => {
    if (String(input).includes('turnstile/v0/siteverify')) {
      return makeTurnstileOkResponse();
    }
    return new Response(
      JSON.stringify({
        html_url: 'https://github.com/SSBContestRunner/ssb_runner/issues/1000',
      }),
      { status: 201, headers: { 'content-type': 'application/json' } },
    );
  };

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
  const fakeFetch: typeof fetch = async (input) => {
    if (String(input).includes('turnstile/v0/siteverify')) {
      return makeTurnstileOkResponse();
    }
    return new Response('rate limit', { status: 403 });
  };

  const res = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv(),
    fakeFetch,
  );
  assert.equal(res.status, 502);
});

test('rejects missing or oversized Turnstile token with 403 without calling upstream', async () => {
  let fetchCalled = false;
  const fakeFetch: typeof fetch = async () => {
    fetchCalled = true;
    return new Response('', { status: 500 });
  };

  const missing = await handleCrashRequest(
    makeRequest(validPayload(), { turnstileToken: null }),
    baseEnv(),
    fakeFetch,
  );
  assert.equal(missing.status, 403);
  assert.equal(fetchCalled, false);

  const oversized = await handleCrashRequest(
    makeRequest(validPayload(), { turnstileToken: 'x'.repeat(2049) }),
    baseEnv(),
    fakeFetch,
  );
  assert.equal(oversized.status, 403);
  assert.equal(fetchCalled, false);
});

test('accepts Turnstile token from cf-turnstile-response body fallback', async () => {
  let receivedToken = '';
  const fakeFetch: typeof fetch = async (input, init) => {
    const url = String(input);
    if (url.includes('turnstile/v0/siteverify')) {
      receivedToken =
        new URLSearchParams(String(init?.body ?? '')).get('response') ?? '';
      return makeTurnstileOkResponse();
    }
    return new Response(
      JSON.stringify({
        html_url: 'https://github.com/SSBContestRunner/ssb_runner/issues/1001',
      }),
      { status: 201, headers: { 'content-type': 'application/json' } },
    );
  };

  const res = await handleCrashRequest(
    makeRequest(
      validPayload({ 'cf-turnstile-response': 'body_turnstile_token_abc' }),
      { turnstileToken: null },
    ),
    baseEnv(),
    fakeFetch,
  );
  assert.equal(res.status, 201);
  assert.equal(receivedToken, 'body_turnstile_token_abc');
});

test('fails closed with 503 when Turnstile secret or hostnames are missing', async () => {
  let fetchCalled = false;
  const fakeFetch: typeof fetch = async () => {
    fetchCalled = true;
    return new Response('', { status: 200 });
  };

  const noSecret = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ TURNSTILE_SECRET: '' }),
    fakeFetch,
  );
  assert.equal(noSecret.status, 503);
  assert.equal(fetchCalled, false);

  const noHostnames = await handleCrashRequest(
    makeRequest(validPayload()),
    baseEnv({ TURNSTILE_HOSTNAMES: '' }),
    fakeFetch,
  );
  assert.equal(noHostnames.status, 503);
  assert.equal(fetchCalled, false);
});

test('fails closed with 403 on Turnstile rejection, mismatch, or network error', async () => {
  const cases: Array<{
    name: string;
    responder: () => Promise<Response>;
  }> = [
    {
      name: 'success=false',
      responder: async () =>
        makeTurnstileOkResponse({
          success: false,
          'error-codes': ['timeout-or-duplicate'],
        }),
    },
    {
      name: 'action mismatch',
      responder: async () =>
        makeTurnstileOkResponse({ action: 'other_action' }),
    },
    {
      name: 'hostname mismatch',
      responder: async () =>
        makeTurnstileOkResponse({ hostname: 'evil.example' }),
    },
    {
      name: 'siteverify non-2xx',
      responder: async () => new Response('upstream error', { status: 500 }),
    },
    {
      name: 'siteverify network error',
      responder: async () => {
        throw new Error('network timeout');
      },
    },
  ];

  for (const tc of cases) {
    let githubCalled = false;
    const res = await handleCrashRequest(
      makeRequest(validPayload()),
      baseEnv(),
      async (input) => {
        if (String(input).includes('turnstile/v0/siteverify')) {
          return tc.responder();
        }
        githubCalled = true;
        return new Response('', { status: 201 });
      },
    );
    assert.equal(res.status, 403, `expected 403 for ${tc.name}`);
    assert.equal(
      githubCalled,
      false,
      `GitHub must not be called for ${tc.name}`,
    );
  }
});

test('allows bypassing Turnstile only when TURNSTILE_REQUIRED is explicitly false', async () => {
  let siteverifyCalled = false;
  const res = await handleCrashRequest(
    makeRequest(validPayload(), { turnstileToken: null }),
    baseEnv({ TURNSTILE_REQUIRED: 'false', TURNSTILE_SECRET: '' }),
    async (input) => {
      if (String(input).includes('turnstile/v0/siteverify')) {
        siteverifyCalled = true;
      }
      return new Response(
        JSON.stringify({
          html_url:
            'https://github.com/SSBContestRunner/ssb_runner/issues/1002',
        }),
        { status: 201, headers: { 'content-type': 'application/json' } },
      );
    },
  );
  assert.equal(res.status, 201);
  assert.equal(siteverifyCalled, false);
});

test('rejects nightly origin on production and missing required headers', async () => {
  for (const [options, status] of [
    [{ origin: 'https://nightly.ssbrunner.com' }, 403],
    [{ origin: null }, 403],
    [{ secFetchSite: null }, 403],
    [{ contentType: null }, 415],
  ] as const) {
    const request = makeRequest(validPayload(), options);
    if ('contentType' in options) request.headers.delete('content-type');
    assert.equal((await handleCrashRequest(request, baseEnv())).status, status);
  }
});
