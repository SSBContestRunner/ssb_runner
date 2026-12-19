import assert from 'node:assert/strict';
import test from 'node:test';
import {
  loadConfig,
  type WranglerEnvConfig,
  type WranglerObservability,
} from './wrangler.ts';

function assertValidCompatibilityDate(
  dateStr: string | undefined,
  label: string,
): void {
  assert.ok(dateStr, `${label} must set compatibility_date`);
  assert.match(
    dateStr,
    /^\d{4}-\d{2}-\d{2}$/,
    `${label} compatibility_date "${dateStr}" must be YYYY-MM-DD`,
  );

  // Confirm it is a real calendar date (rejects e.g. 2026-02-30).
  const parsed = new Date(`${dateStr}T00:00:00.000Z`);
  assert.equal(
    Number.isNaN(parsed.getTime()),
    false,
    `${label} compatibility_date "${dateStr}" is not a valid calendar date`,
  );
  assert.equal(
    parsed.toISOString().slice(0, 10),
    dateStr,
    `${label} compatibility_date "${dateStr}" rolled over when parsed`,
  );

  // Cloudflare API rejects compatibility_date > today in UTC with code 10021.
  // Developers in UTC+ timezones can inadvertently write tomorrow's UTC date.
  const todayUtc = new Date().toISOString().slice(0, 10);
  assert.ok(
    dateStr <= todayUtc,
    `${label} compatibility_date "${dateStr}" is in the future relative to UTC today ("${todayUtc}"); Cloudflare API rejects future UTC dates with code 10021`,
  );
}

function assertObservabilityEnabled(
  observability: WranglerObservability | undefined,
  label: string,
): void {
  assert.equal(
    observability?.enabled,
    true,
    `${label} must enable observability logs`,
  );
  assert.equal(
    observability?.traces?.enabled,
    true,
    `${label} must enable observability traces`,
  );
}

test('wrangler compatibility_date is valid and never ahead of UTC today', () => {
  for (const file of [
    'web/wrangler.jsonc',
    'crash-proxy/wrangler.jsonc',
    'share/wrangler.jsonc',
    'leaderboard/wrangler.jsonc',
    'leaderboard/wrangler.ingest.jsonc',
    'leaderboard/wrangler.desktop.jsonc',
  ]) {
    const config = loadConfig(file);
    assertValidCompatibilityDate(config.compatibility_date, file);
    for (const [envName, envConfig] of Object.entries(config.env ?? {})) {
      if (envConfig.compatibility_date !== undefined) {
        assertValidCompatibilityDate(
          envConfig.compatibility_date,
          `${file} (env.${envName})`,
        );
      }
    }
  }
});

test('share config serves static assets on single canonical s.ssbrunner.com', () => {
  const share = loadConfig('share/wrangler.jsonc');
  assert.equal(share.name, 'ssb-runner-share');
  assert.equal(
    share.assets?.directory,
    './public',
    'share must point assets.directory to ./public',
  );
  assert.equal(
    share.assets?.not_found_handling,
    'single-page-application',
    'share must use single-page-application handling',
  );
  assert.equal(
    share.preview_urls,
    true,
    'share must enable preview_urls for pre-merge device verification',
  );
  assert.deepEqual(share.routes, [
    { pattern: 's.ssbrunner.com', custom_domain: true },
  ]);
  assert.equal(
    share.env,
    undefined,
    'share must not define channel-specific env overrides',
  );
});

test('leaderboard worker config defines isolated stable/nightly bindings and fail-closed vars', () => {
  const config = loadConfig('leaderboard/wrangler.jsonc');
  assert.equal(config.name, 'ssb-runner-leaderboard');
  assert.equal(config.main, 'src/index.ts');
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);

  const d1BindingNames = ['LEADERBOARD_DB'];
  const r2BindingNames = [
    'LEADERBOARD_PACKS',
    'LEADERBOARD_DETAILS',
    'LEADERBOARD_LEDGER',
    'LEADERBOARD_SECURITY_LOG',
    'LEADERBOARD_SETTLEMENT_LOG',
    'LEADERBOARD_ARCHIVE',
  ];
  const requiredVars = [
    'HOST_MODE',
    'ALLOWED_ORIGINS',
    'MANIFEST_TRUST',
    'ISSUE_NEW_MANIFEST_VERSIONS',
    'MIN_MANIFEST_VERSION',
    'START_GRACE_MS',
    'SUBMIT_GRACE_MS',
    'CLOCK_TOLERANCE_MS',
    'RESERVATION_TTL_MS',
    'TOKEN_TTL_DAYS',
    'TOKEN_IDLE_DAYS',
    'DETAILS_RETENTION_DAYS',
    'AUDIT_WINDOW_DAYS',
    'CONSENT_VERSION',
    'ENABLE_REGISTRATION',
    'ENABLE_ISSUE',
    'ENABLE_SUBMIT',
    'ENABLE_PUBLIC_LEADERBOARD',
    'READONLY_MODE',
    'ADMIN_ACCESS_PUBLIC_KEY',
    'ADMIN_ACCESS_ISS',
    'ADMIN_ACCESS_AUD',
  ];

  const channels: Array<{
    name: string;
    env: WranglerEnvConfig;
    expectedRoute: string;
    expectedOrigin: string;
  }> = [
    {
      name: 'stable',
      env: config,
      expectedRoute: 'app.ssbrunner.com/api/lb/*',
      expectedOrigin: 'https://app.ssbrunner.com',
    },
    {
      name: 'nightly',
      env: config.env?.nightly ?? {},
      expectedRoute: 'nightly.ssbrunner.com/api/lb/*',
      expectedOrigin: 'https://nightly.ssbrunner.com',
    },
  ];

  const dbIdsByChannel: Record<string, string> = {};
  const bucketNamesByChannel: Record<string, string> = {};

  for (const channel of channels) {
    assert.equal(
      channel.env.workers_dev,
      false,
      `leaderboard (${channel.name}) workers_dev`,
    );
    assert.equal(
      channel.env.preview_urls,
      false,
      `leaderboard (${channel.name}) preview_urls`,
    );
    assert.deepEqual(
      channel.env.routes,
      [{ pattern: channel.expectedRoute, zone_name: 'ssbrunner.com' }],
      `leaderboard (${channel.name}) route`,
    );
    assertObservabilityEnabled(
      channel.env.observability,
      `leaderboard (${channel.name})`,
    );
    const traceRate =
      channel.env.observability?.traces?.head_sampling_rate ?? 1;
    assert.ok(
      traceRate > 0 && traceRate <= 0.25,
      `leaderboard (${channel.name}) trace sampling must stay <= 0.25`,
    );
    const d1Bindings = channel.env.d1_databases ?? [];
    for (const bindingName of d1BindingNames) {
      const binding = d1Bindings.find((entry) => entry.binding === bindingName);
      assert.ok(
        binding,
        `leaderboard (${channel.name}) missing D1 ${bindingName}`,
      );
      assert.match(
        binding.database_id ?? '',
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/,
        `leaderboard (${channel.name}) ${bindingName} database_id must be UUID-shaped`,
      );
      assert.ok(
        !/production|live/i.test(binding.database_id ?? ''),
        'database ids must remain placeholder-safe',
      );
      dbIdsByChannel[`${channel.name}:${bindingName}`] =
        binding.database_id ?? '';
    }
    const r2Bindings = channel.env.r2_buckets ?? [];
    for (const bindingName of r2BindingNames) {
      const binding = r2Bindings.find((entry) => entry.binding === bindingName);
      assert.ok(
        binding,
        `leaderboard (${channel.name}) missing R2 ${bindingName}`,
      );
      assert.ok(
        (binding.bucket_name ?? '').length > 0,
        `leaderboard (${channel.name}) ${bindingName} bucket_name required`,
      );
      bucketNamesByChannel[`${channel.name}:${bindingName}`] =
        binding.bucket_name ?? '';
    }
    const vars = channel.env.vars ?? {};
    for (const key of requiredVars) {
      assert.ok(
        typeof vars[key] === 'string' && vars[key].length > 0,
        `leaderboard (${channel.name}) missing var ${key}`,
      );
    }
    assert.equal(
      vars.ALLOWED_ORIGINS,
      channel.expectedOrigin,
      `leaderboard (${channel.name}) ALLOWED_ORIGINS must match exact host`,
    );
    assert.equal(vars.HOST_MODE, 'web');
    for (const flag of [
      'ENABLE_REGISTRATION',
      'ENABLE_ISSUE',
      'ENABLE_SUBMIT',
      'ENABLE_PUBLIC_LEADERBOARD',
    ]) {
      assert.equal(
        vars[flag],
        'false',
        `leaderboard (${channel.name}) ${flag} must default OFF`,
      );
    }
    assert.equal(
      vars.READONLY_MODE,
      'true',
      `leaderboard (${channel.name}) must default read-only`,
    );
    for (const [key, value] of Object.entries(vars)) {
      assert.ok(
        !/SECRET|PASSWORD|PRIVATE_KEY|SIGNING|SEED_HEX/i.test(key),
        `leaderboard (${channel.name}) var ${key} looks like a secret`,
      );
      assert.ok(
        !/BEGIN PRIVATE KEY|seedHex|SECRET=/i.test(value),
        `leaderboard (${channel.name}) var ${key} contains secret-looking material`,
      );
      assert.ok(
        !value.includes('"secret"'),
        `leaderboard (${channel.name}) var ${key} contains secret material`,
      );
    }
    const trust = JSON.parse(vars.MANIFEST_TRUST) as {
      minManifestVersion: number;
      versions: Record<
        string,
        { keyId: string; alg: string; publicKey: string }
      >;
    };
    assert.equal(
      trust.minManifestVersion,
      Number(vars.MIN_MANIFEST_VERSION),
      'trust minManifestVersion must match MIN_MANIFEST_VERSION',
    );
    const issueNew = JSON.parse(vars.ISSUE_NEW_MANIFEST_VERSIONS) as number[];
    assert.ok(Array.isArray(issueNew) && issueNew.length > 0);
    for (const version of issueNew) {
      assert.ok(
        trust.versions[String(version)],
        'issue_new version must exist in trust',
      );
    }
    for (const entry of Object.values(trust.versions)) {
      assert.equal(entry.alg, 'Ed25519');
      assert.ok(entry.keyId.length > 0);
      assert.ok(entry.publicKey.length > 0);
    }
    assert.doesNotMatch(
      JSON.stringify(trust),
      /test-lb-2026-01|Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA/,
      'fixture test key must never be configured in deployment vars',
    );
  }

  // Stable and nightly must never share D1 database ids or R2 buckets.
  for (const bindingName of d1BindingNames) {
    assert.notEqual(
      dbIdsByChannel[`stable:${bindingName}`],
      dbIdsByChannel[`nightly:${bindingName}`],
      `leaderboard D1 ${bindingName} must be distinct between stable and nightly`,
    );
  }
  for (const bindingName of r2BindingNames) {
    assert.notEqual(
      bucketNamesByChannel[`stable:${bindingName}`],
      bucketNamesByChannel[`nightly:${bindingName}`],
      `leaderboard R2 ${bindingName} must be distinct between stable and nightly`,
    );
  }
  assert.notEqual(
    config.vars?.ADMIN_ACCESS_AUD,
    config.env?.nightly?.vars?.ADMIN_ACCESS_AUD,
    'leaderboard admin aud must be distinct per channel',
  );
  assert.notEqual(
    config.vars?.MANIFEST_TRUST,
    config.env?.nightly?.vars?.MANIFEST_TRUST,
    'leaderboard trust config must be distinct per channel',
  );

  // Narrow ingest worker has its own host route and never exposes public vars/secrets.
  const ingest = loadConfig('leaderboard/wrangler.ingest.jsonc');
  assert.equal(ingest.name, 'ssb-runner-leaderboard-ingest');
  assert.equal(ingest.main, 'src/ingest.ts');
  assert.equal(ingest.workers_dev, false);
  assert.equal(ingest.preview_urls, false);
  assert.deepEqual(ingest.routes, [
    {
      pattern: 'app.ssbrunner.com/api/lb/ingest/*',
      zone_name: 'ssbrunner.com',
    },
  ]);
  assert.ok(
    typeof ingest.vars?.MANIFEST_TRUST === 'string',
    'ingest worker must carry read-only manifest trust config',
  );
  for (const [key, value] of Object.entries(ingest.vars ?? {})) {
    assert.ok(
      !/SECRET|PASSWORD|PRIVATE_KEY|TOKEN|SIGNING|SEED_HEX/i.test(key),
      `ingest var ${key} must not hold credentials`,
    );
    assert.ok(!value.includes('secret'), `ingest var ${key} contains secret`);
  }
});

test('web and crash-proxy configs stay aligned across stable and nightly channels', () => {
  const web = loadConfig('web/wrangler.jsonc');
  const proxy = loadConfig('crash-proxy/wrangler.jsonc');

  const channels: Array<{
    name: string;
    expectedHost: string;
    webCfg: WranglerEnvConfig;
    proxyCfg: WranglerEnvConfig;
  }> = [
    {
      name: 'stable',
      expectedHost: 'app.ssbrunner.com',
      webCfg: web,
      proxyCfg: proxy,
    },
    {
      name: 'nightly',
      expectedHost: 'nightly.ssbrunner.com',
      webCfg: web.env?.nightly ?? {},
      proxyCfg: proxy.env?.nightly ?? {},
    },
  ];

  const seenRateLimitNamespaces = new Set<string>();

  for (const { name, expectedHost, webCfg, proxyCfg } of channels) {
    assert.equal(
      webCfg.assets?.directory,
      '../../../build/web',
      `web (${name}) must point assets.directory to ../../../build/web`,
    );
    assert.deepEqual(webCfg.routes, [
      { pattern: expectedHost, custom_domain: true },
    ]);
    assertObservabilityEnabled(webCfg.observability, `web (${name})`);

    assert.equal(
      proxyCfg.workers_dev,
      false,
      `crash-proxy (${name}) must disable workers.dev`,
    );
    assert.equal(
      proxyCfg.preview_urls,
      false,
      `crash-proxy (${name}) must disable preview_urls`,
    );
    assert.deepEqual(proxyCfg.routes, [
      { pattern: `${expectedHost}/api/crash`, zone_name: 'ssbrunner.com' },
    ]);
    assert.equal(
      proxyCfg.vars?.ALLOWED_ORIGINS,
      `https://${expectedHost}`,
      `crash-proxy (${name}) ALLOWED_ORIGINS must match web host`,
    );
    assert.equal(
      proxyCfg.vars?.TURNSTILE_REQUIRED,
      'true',
      `crash-proxy (${name}) must enforce Turnstile verification`,
    );
    assert.equal(
      proxyCfg.vars?.TURNSTILE_ACTION,
      'crash_report',
      `crash-proxy (${name}) TURNSTILE_ACTION must match frontend action`,
    );
    assert.equal(
      proxyCfg.vars?.TURNSTILE_HOSTNAMES,
      expectedHost,
      `crash-proxy (${name}) TURNSTILE_HOSTNAMES must match exact deployment host`,
    );
    assert.ok(
      !proxyCfg.vars?.TURNSTILE_HOSTNAMES?.includes('localhost') &&
        !proxyCfg.vars?.TURNSTILE_HOSTNAMES?.includes('127.0.0.1'),
      `crash-proxy (${name}) TURNSTILE_HOSTNAMES must never allow localhost or 127.0.0.1`,
    );
    assertObservabilityEnabled(proxyCfg.observability, `crash-proxy (${name})`);
    const traceRate = proxyCfg.observability?.traces?.head_sampling_rate ?? 1;
    assert.ok(
      traceRate > 0 && traceRate <= 0.25,
      `crash-proxy (${name}) trace head_sampling_rate (${traceRate}) must stay <= 0.25 to protect observability quota`,
    );

    assert.ok(
      (proxyCfg.ratelimits?.length ?? 0) >= 2,
      `crash-proxy (${name}) must define burst and minute rate limits`,
    );
    for (const rl of proxyCfg.ratelimits ?? []) {
      assert.equal(
        seenRateLimitNamespaces.has(rl.namespace_id),
        false,
        `duplicate rate limit namespace_id "${rl.namespace_id}" in crash-proxy (${name})`,
      );
      seenRateLimitNamespaces.add(rl.namespace_id);
    }
  }
});
