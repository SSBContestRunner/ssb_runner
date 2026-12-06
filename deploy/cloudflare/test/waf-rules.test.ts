import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import {
  loadWafSpec,
  mergePhaseRules,
  selectManagedRules,
} from '../scripts/apply-waf-rules.mjs';

const CLOUDFLARE_DIR = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
);

test('WAF spec fits Cloudflare Free plan limits and aligns with crash-proxy routes', () => {
  const spec = loadWafSpec();
  assert.equal(spec.zone_name, 'ssbrunner.com');
  assert.equal(spec.plan, 'free');

  const customPhase = spec.phases.http_request_firewall_custom;
  assert.ok(customPhase, 'http_request_firewall_custom phase must exist');
  assert.ok(
    customPhase.rules.length <= customPhase.free_plan_max_rules,
    'custom rules must fit within Free-plan limit (5)',
  );
  assert.equal(customPhase.free_plan_max_rules, 5);

  const edgeFilter = customPhase.rules.find(
    (r: { ref: string }) => r.ref === 'ssb_crash_proxy_edge_filter',
  );
  assert.ok(edgeFilter, 'missing P0 edge filter custom rule');
  assert.equal(edgeFilter.action, 'block');
  assert.ok(edgeFilter.expression.includes('app.ssbrunner.com'));
  assert.ok(edgeFilter.expression.includes('nightly.ssbrunner.com'));
  assert.ok(edgeFilter.expression.includes('/api/crash'));
  // Ensure missing headers fail closed via `not (...)` rather than bare `ne`.
  assert.ok(
    edgeFilter.expression.includes(
      'not (http.request.headers["sec-fetch-site"][0] eq "same-origin")',
    ),
  );
  assert.ok(
    edgeFilter.expression.includes(
      'not starts_with(lower(http.request.headers["content-type"][0]), "application/json")',
    ),
  );

  const turnstileRule = customPhase.rules.find(
    (r: { ref: string }) =>
      r.ref === 'ssb_crash_proxy_require_turnstile_header',
  );
  assert.ok(turnstileRule, 'missing P1 Turnstile header custom rule');
  assert.equal(turnstileRule.stage, 'P1');
  assert.equal(turnstileRule.action, 'block');
  assert.ok(
    turnstileRule.expression.includes(
      'not (len(http.request.headers["x-turnstile-token"][0]) ge 20',
    ),
  );

  const rlPhase = spec.phases.http_ratelimit;
  assert.ok(rlPhase, 'http_ratelimit phase must exist');
  assert.equal(rlPhase.free_plan_max_rules, 1);
  assert.equal(rlPhase.rules.length, 1);
  const rlRule = rlPhase.rules[0];
  assert.equal(rlRule.action, 'block');
  assert.deepEqual(rlRule.ratelimit.characteristics, ['cf.colo.id', 'ip.src']);
  assert.equal(rlRule.ratelimit.period, 10);
  assert.equal(rlRule.ratelimit.mitigation_timeout, 10);
  assert.ok(
    rlRule.ratelimit.requests_per_period >= 2 &&
      rlRule.ratelimit.requests_per_period <= 5,
  );

  // Cross-check that every crash-proxy route hostname appears in the WAF rules.
  const proxyRaw = fs.readFileSync(
    path.join(CLOUDFLARE_DIR, 'crash-proxy', 'wrangler.jsonc'),
    'utf8',
  );
  for (const host of ['app.ssbrunner.com', 'nightly.ssbrunner.com']) {
    assert.ok(proxyRaw.includes(`${host}/api/crash`));
    assert.ok(edgeFilter.expression.includes(host));
    assert.ok(turnstileRule.expression.includes(host));
    assert.ok(rlRule.expression.includes(host));
  }
});

test('selectManagedRules supports P0-only rollout and strips internal stage field', () => {
  const spec = loadWafSpec();
  const customRules = spec.phases.http_request_firewall_custom.rules;

  const p0Only = selectManagedRules(customRules, { p0Only: true });
  assert.equal(p0Only.length, 1);
  assert.equal(p0Only[0].ref, 'ssb_crash_proxy_edge_filter');
  assert.equal('stage' in p0Only[0], false);

  const all = selectManagedRules(customRules, { p0Only: false });
  assert.equal(all.length, 2);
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
