import assert from 'node:assert/strict';

import test from 'node:test';
import {
  loadWafSpec,
  mergePhaseRules,
  selectManagedRules,
} from '../scripts/apply-waf-rules.mjs';
import { loadConfig, parseJsonc, type WranglerConfig } from './wrangler.ts';

const hosts = ['app.ssbrunner.com', 'nightly.ssbrunner.com'];
const scope = `http.host in {"${hosts.join('" "')}"} and http.request.uri.path eq "/api/crash"`;
const pairs = hosts
  .map(
    (host) =>
      `(http.host eq "${host}" and http.request.headers["origin"][0] eq "https://${host}")`,
  )
  .join(' or ');
const edge = `(${scope}) and (http.request.method ne "POST" or
 not starts_with(lower(http.request.headers["content-type"][0]), "application/json") or
 not (http.request.headers["sec-fetch-site"][0] eq "same-origin") or not (${pairs}))`;
const token = 'len(http.request.headers["x-turnstile-token"][0])';
const header = `(${scope}) and not (${token} ge 20 and ${token} le 2048)`;
const crawlerHosts = [
  'ssbrunner.com',
  'app.ssbrunner.com',
  'nightly.ssbrunner.com',
  's.ssbrunner.com',
];
const crawlerUserAgents = [
  'claudebot',
  'claude-web',
  'claude-user',
  'claude-searchbot',
  'anthropic-ai',
];
const crawlerBlock = `(http.host in {"${crawlerHosts.join('" "')}"}) and (${crawlerUserAgents
  .map((ua) => `lower(http.user_agent) contains "${ua}"`)
  .join(' or ')})`;
const limits = {
  characteristics: ['cf.colo.id', 'ip.src'],
  period: 10,
  requests_per_period: 3,
  mitigation_timeout: 10,
};

function checkRoutes(config: WranglerConfig) {
  for (const [i, host] of hosts.entries()) {
    const env = i === 0 ? config : config.env?.nightly;
    const label = i === 0 ? 'production' : 'nightly';
    assert.ok(env, label);
    assert.deepEqual(
      env.routes,
      [{ pattern: `${host}/api/crash`, zone_name: 'ssbrunner.com' }],
      `${label} routes`,
    );
    for (const [key, value] of Object.entries({
      ALLOWED_ORIGINS: `https://${host}`,
      TURNSTILE_HOSTNAMES: host,
      TURNSTILE_REQUIRED: 'true',
      TURNSTILE_ACTION: 'crash_report',
    })) {
      assert.equal(env.vars?.[key], value, `${label} ${key}`);
    }
  }
}

function tokens(expression: string) {
  return expression.match(/"(?:[^"\\]|\\.)*"|[\w.]+|[^\s]/gu) ?? [];
}

function checkRules(spec: ReturnType<typeof loadWafSpec>) {
  assert.equal(spec.zone_name, 'ssbrunner.com');
  assert.equal(spec.plan, 'free');
  const custom = spec.phases.http_request_firewall_custom;
  const rate = spec.phases.http_ratelimit;
  assert.equal(custom.free_plan_max_rules, 5);
  assert.equal(rate.free_plan_max_rules, 1);
  assert.equal(custom.rules.length, 3);
  assert.equal(rate.rules.length, 1);
  for (const [phase, ref, stage, expression] of [
    [custom, 'ssb_crash_proxy_edge_filter', 'P0', edge],
    [custom, 'ssb_crash_proxy_require_turnstile_header', 'P1', header],
    [custom, 'ssb_block_anthropic_crawlers', 'P0', crawlerBlock],
    [rate, 'ssb_crash_proxy_ip_rate_limit', 'P0', scope],
  ] as const) {
    const matches = phase.rules.filter((r: { ref: string }) => r.ref === ref);
    assert.equal(matches.length, 1, ref);
    const [{ description, expression: actual, ...fields }] = matches;
    assert.deepEqual(
      fields,
      {
        ref,
        stage,
        enabled: true,
        action: 'block',
        ...(phase === rate ? { ratelimit: limits } : {}),
      },
      `${ref} fields`,
    );
    const got = tokens(actual);
    const expected = tokens(expression);
    for (let i = 0; i < Math.max(got.length, expected.length); i++) {
      assert.equal(got[i], expected[i], `${ref} token ${i}`);
    }
  }
}

function failureAt(field: string) {
  return (error: unknown) =>
    error instanceof assert.AssertionError &&
    error.message.split('\n', 1)[0] === field;
}

const config = loadConfig('crash-proxy/wrangler.jsonc');
test('exact crash routes and managed rules', () => {
  checkRoutes(config);
  checkRules(loadWafSpec());
  assert.throws(
    () =>
      checkRoutes(
        parseJsonc<WranglerConfig>(
          '/* app.ssbrunner.com/api/crash */ {"routes":[]}',
        ),
      ),
    /production routes/,
  );
});

for (const [i, host] of hosts.entries()) {
  const label = i === 0 ? 'production' : 'nightly';
  const other = hosts[1 - i];
  test(`${label} rejects route and variable drift`, () => {
    for (const routes of [
      [],
      [host, host],
      [host, other],
      [other],
      [`${host}.invalid`],
    ]) {
      const copy = structuredClone(config);
      const env = i === 0 ? copy : copy.env?.nightly;
      assert.ok(env);
      env.routes = routes.map((h) => ({
        pattern: `${h}/api/crash`,
        zone_name: 'ssbrunner.com',
      }));
      assert.throws(() => checkRoutes(copy), failureAt(`${label} routes`));
    }
    for (const [key, value] of [
      ['ALLOWED_ORIGINS', `https://${other}`],
      ['ALLOWED_ORIGINS', `http://${host}`],
      ['TURNSTILE_HOSTNAMES', other],
      ['TURNSTILE_HOSTNAMES', `${host},${host}`],
      ['TURNSTILE_REQUIRED', 'false'],
      ['TURNSTILE_ACTION', 'other'],
    ]) {
      const copy = structuredClone(config);
      const env = i === 0 ? copy : copy.env?.nightly;
      assert.ok(env);
      assert.ok(env.vars);
      env.vars[key] = value;
      assert.throws(() => checkRoutes(copy), failureAt(`${label} ${key}`));
    }
  });
}

test('matching mistakes in Wrangler and WAF still fail independently', () => {
  const copy = structuredClone(config);
  assert.ok(copy.vars && copy.env?.nightly?.vars);
  const spec = loadWafSpec();
  const filter = spec.phases.http_request_firewall_custom.rules.find(
    (rule: { ref: string }) => rule.ref === 'ssb_crash_proxy_edge_filter',
  );
  const origin = copy.vars.ALLOWED_ORIGINS;
  const other = copy.env.nightly.vars.ALLOWED_ORIGINS;
  copy.vars.ALLOWED_ORIGINS = other;
  filter.expression = filter.expression.replace(origin, other);
  assert.throws(
    () => checkRoutes(copy),
    failureAt('production ALLOWED_ORIGINS'),
  );
  assert.throws(() => checkRules(spec), /ssb_crash_proxy_edge_filter token/);
});

for (const phase of ['http_request_firewall_custom', 'http_ratelimit']) {
  for (const original of loadWafSpec().phases[phase].rules) {
    const ref = original.ref;
    test(`${ref} rejects policy changes`, () => {
      function reject(change: (rule: typeof original) => void) {
        const spec = loadWafSpec();
        change(
          spec.phases[phase].rules.find(
            (rule: { ref: string }) => rule.ref === ref,
          ),
        );
        assert.throws(
          () => checkRules(spec),
          (error: unknown) =>
            error instanceof assert.AssertionError &&
            error.message.startsWith(`${ref} `),
        );
      }
      reject((r) => {
        r.enabled = false;
      });
      reject((r) => {
        r.stage = 'other';
      });
      reject((r) => {
        r.action = 'skip';
      });
      if (ref === 'ssb_block_anthropic_crawlers') {
        const crawlerEdits = [
          [' in ', ' contains '],
          [' and ', ' or '],
          [' or ', ' and '],
          ['contains', 'eq'],
        ];
        for (const host of crawlerHosts) {
          for (const replacement of [
            '',
            '"other.example"',
            `"${host}" "${host}"`,
          ]) {
            crawlerEdits.push([`"${host}"`, replacement]);
          }
        }
        for (const ua of crawlerUserAgents) {
          crawlerEdits.push([`"${ua}"`, '"other-bot"']);
        }
        for (const [from, to] of crawlerEdits) {
          reject((r) => {
            r.expression = r.expression.replace(from, to);
          });
        }
        return;
      }
      const edits = [
        [' in ', ' contains '],
        ['path eq', 'path contains'],
        [' and ', ' or '],
        ['/api/crash', '/api/crash '],
      ];
      for (const host of hosts)
        for (const replacement of [
          '',
          '"other.example"',
          `"${host}" "${host}"`,
        ])
          edits.push([`"${host}"`, replacement]);
      if (ref.endsWith('edge_filter'))
        edits.push(
          ['not (', '('],
          ['same-origin', 'cross-site'],
          [`https://${hosts[0]}`, `https://${hosts[1]}`],
          ['POST', 'GET'],
          ['content-type', 'other'],
          [')', ''],
        );
      if (original.stage === 'P1')
        edits.push(
          ['ge 20', 'ge 19'],
          ['le 2048', 'le 2049'],
          ['and not', 'and'],
        );
      for (const [from, to] of edits)
        reject((r) => {
          r.expression = r.expression.replace(from, to);
        });
      if (original.ratelimit)
        for (const key of Object.keys(limits))
          reject((r) => {
            r.ratelimit[key] = key === 'characteristics' ? ['ip.src'] : 4;
          });
    });
  }
}
test('selectManagedRules supports P0-only rollout and strips internal stage field', () => {
  const spec = loadWafSpec();
  const customRules = spec.phases.http_request_firewall_custom.rules;

  const p0Only = selectManagedRules(customRules, { p0Only: true });
  assert.equal(p0Only.length, 2);
  assert.deepEqual(
    p0Only.map((r: { ref: string }) => r.ref),
    ['ssb_crash_proxy_edge_filter', 'ssb_block_anthropic_crawlers'],
  );
  assert.ok(p0Only.every((r: Record<string, unknown>) => !('stage' in r)));

  const all = selectManagedRules(customRules, { p0Only: false });
  assert.equal(all.length, 3);
  assert.ok(all.every((r: Record<string, unknown>) => !('stage' in r)));
});

test('mergePhaseRules updates managed refs in place while preserving unrelated rules', () => {
  const existing = [
    {
      id: 'rule-unrelated',
      version: '1',
      ref: 'user_custom_rule',
      action: 'managed_challenge',
      expression: 'ip.geoip.country eq "XX"',
    },
    {
      id: 'rule-old-managed',
      version: '1',
      ref: 'ssb_crash_proxy_edge_filter',
      action: 'block',
      expression: 'old-expression',
    },
  ];

  const managed = [
    {
      ref: 'ssb_crash_proxy_edge_filter',
      action: 'block',
      expression: 'new-expression',
    },
    {
      ref: 'ssb_crash_proxy_require_turnstile_header',
      action: 'block',
      expression: 'turnstile-expression',
    },
  ];

  const merged = mergePhaseRules(existing, managed);
  assert.equal(merged.length, 3);
  assert.equal(merged[0].ref, 'user_custom_rule');
  assert.equal('id' in merged[0], false);
  assert.equal(merged[1].ref, 'ssb_crash_proxy_edge_filter');
  assert.equal(merged[1].expression, 'new-expression');
  assert.equal(merged[2].ref, 'ssb_crash_proxy_require_turnstile_header');
});
