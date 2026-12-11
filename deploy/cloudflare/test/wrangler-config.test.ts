import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const CLOUDFLARE_DIR = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
);

interface WranglerRoute {
  pattern: string;
  custom_domain?: boolean;
  zone_name?: string;
}

interface WranglerObservability {
  enabled?: boolean;
  traces?: {
    enabled?: boolean;
    head_sampling_rate?: number;
  };
}

interface WranglerRateLimit {
  name: string;
  namespace_id: string;
  simple?: {
    limit: number;
    period: number;
  };
}

interface WranglerEnvConfig {
  compatibility_date?: string;
  workers_dev?: boolean;
  preview_urls?: boolean;
  assets?: {
    directory?: string;
    not_found_handling?: string;
  };
  routes?: WranglerRoute[];
  vars?: Record<string, string>;
  ratelimits?: WranglerRateLimit[];
  observability?: WranglerObservability;
}

interface WranglerConfig extends WranglerEnvConfig {
  name: string;
  main?: string;
  compatibility_date: string;
  env?: Record<string, WranglerEnvConfig>;
}

/**
 * Strips `//` and `/* ... *\/` comments and trailing commas from JSONC while
 * preserving string literals (e.g., `https://...` URLs).
 */
function parseJsonc<T>(raw: string): T {
  let out = '';
  let inString = false;
  let escaped = false;
  let i = 0;

  while (i < raw.length) {
    const ch = raw[i];
    if (ch === undefined) break;
    const next = raw[i + 1];

    if (inString) {
      out += ch;
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      i += 1;
      continue;
    }

    if (ch === '"') {
      inString = true;
      out += ch;
      i += 1;
      continue;
    }

    if (ch === '/' && next === '/') {
      i += 2;
      while (i < raw.length && raw[i] !== '\n') {
        i += 1;
      }
      continue;
    }

    if (ch === '/' && next === '*') {
      i += 2;
      while (i + 1 < raw.length && !(raw[i] === '*' && raw[i + 1] === '/')) {
        i += 1;
      }
      i += 2;
      continue;
    }

    out += ch;
    i += 1;
  }

  const withoutTrailingCommas = out.replace(/,\s*([}\]])/g, '$1');
  return JSON.parse(withoutTrailingCommas) as T;
}

function loadConfig(relativePath: string): WranglerConfig {
  const fullPath = path.join(CLOUDFLARE_DIR, relativePath);
  return parseJsonc<WranglerConfig>(fs.readFileSync(fullPath, 'utf8'));
}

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

test('share config serves static assets on s.ssbrunner.com and s-nightly.ssbrunner.com', () => {
  const share = loadConfig('share/wrangler.jsonc');
  assert.equal(share.name, 'ssb-runner-share');

  const channels: Array<{
    name: string;
    expectedHost: string;
    cfg: WranglerEnvConfig;
  }> = [
    { name: 'stable', expectedHost: 's.ssbrunner.com', cfg: share },
    {
      name: 'nightly',
      expectedHost: 's-nightly.ssbrunner.com',
      cfg: share.env?.nightly ?? {},
    },
  ];

  for (const { name, expectedHost, cfg } of channels) {
    assert.equal(
      cfg.assets?.directory,
      './public',
      `share (${name}) must point assets.directory to ./public`,
    );
    assert.equal(
      cfg.assets?.not_found_handling,
      'single-page-application',
      `share (${name}) must use single-page-application handling`,
    );
    assert.deepEqual(cfg.routes, [
      { pattern: expectedHost, custom_domain: true },
    ]);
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
