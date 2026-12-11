#!/usr/bin/env node
/**
 * Idempotently syncs the Cloudflare Zone WAF Custom Rules and Rate Limiting
 * Rule declared in `waf/rules.json` onto the target zone's entry-point
 * rulesets (`http_request_firewall_custom` and `http_ratelimit`).
 *
 * Rules are merged by `ref`, so any unrelated rules already present on the zone
 * are preserved untouched.
 *
 * Usage:
 *   node scripts/apply-waf-rules.mjs --dry-run
 *   node scripts/apply-waf-rules.mjs --dry-run --p0-only
 *   CLOUDFLARE_API_TOKEN=... node scripts/apply-waf-rules.mjs --apply
 *   CLOUDFLARE_API_TOKEN=... node scripts/apply-waf-rules.mjs --apply --p0-only
 *
 * Required Cloudflare API Token permissions for `--apply`:
 *   - Zone -> Zone: Read
 *   - Zone -> Firewall Services: Edit  (or Zone WAF: Edit)
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const RULES_PATH = path.resolve(SCRIPT_DIR, '..', 'waf', 'rules.json');
const CF_API_BASE = 'https://api.cloudflare.com/client/v4';

export function loadWafSpec(filePath = RULES_PATH) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

export function selectManagedRules(phaseRules, { p0Only = false } = {}) {
  return phaseRules
    .filter((rule) => !p0Only || rule.stage === 'P0')
    .map(({ stage: _stage, ...apiRule }) => apiRule);
}

/**
 * Merges managed rules (identified by `ref`) into an existing phase rules list
 * without dropping unrelated user rules.
 */
export function mergePhaseRules(existingRules, managedRules) {
  const managedByRef = new Map(managedRules.map((r) => [r.ref, r]));
  const result = [];
  const seen = new Set();

  for (const rule of existingRules) {
    if (rule.ref && managedByRef.has(rule.ref)) {
      result.push(managedByRef.get(rule.ref));
      seen.add(rule.ref);
    } else {
      // Preserve existing unrelated rules; strip read-only metadata fields.
      const { id: _id, version: _version, last_updated: _lu, ...kept } = rule;
      result.push(kept);
    }
  }

  for (const rule of managedRules) {
    if (!seen.has(rule.ref)) {
      result.push(rule);
    }
  }

  return result;
}

async function cfRequest(token, method, apiPath, body) {
  const res = await fetch(`${CF_API_BASE}${apiPath}`, {
    method,
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': 'application/json',
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15_000),
  });
  const text = await res.text();
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    throw new Error(
      `Cloudflare API ${method} ${apiPath} returned HTTP ${res.status}`,
    );
  }
  return { status: res.status, json };
}

async function resolveZoneId(token, zoneName) {
  const { json } = await cfRequest(
    token,
    'GET',
    `/zones?name=${encodeURIComponent(zoneName)}`,
  );
  if (
    !json.success ||
    !Array.isArray(json.result) ||
    json.result.length === 0
  ) {
    throw new Error(
      `Failed to resolve zone "${zoneName}": ${JSON.stringify(json.errors ?? [])}`,
    );
  }
  return json.result[0].id;
}

async function fetchEntrypointRules(token, zoneId, phase) {
  const { status, json } = await cfRequest(
    token,
    'GET',
    `/zones/${zoneId}/rulesets/phases/${phase}/entrypoint`,
  );
  if (status === 404) {
    return [];
  }
  if (!json.success) {
    throw new Error(
      `Failed to read entrypoint ruleset for phase "${phase}": ${JSON.stringify(json.errors ?? [])}`,
    );
  }
  return Array.isArray(json.result?.rules) ? json.result.rules : [];
}

async function putEntrypointRules(token, zoneId, phase, rules) {
  const { json } = await cfRequest(
    token,
    'PUT',
    `/zones/${zoneId}/rulesets/phases/${phase}/entrypoint`,
    { rules },
  );
  if (!json.success) {
    throw new Error(
      `Failed to update entrypoint ruleset for phase "${phase}": ${JSON.stringify(json.errors ?? [])}`,
    );
  }
  return json.result;
}

async function main() {
  const args = new Set(process.argv.slice(2));
  const apply = args.has('--apply');
  const dryRun = args.has('--dry-run') || !apply;
  const p0Only = args.has('--p0-only');

  const spec = loadWafSpec();
  const phaseEntries = Object.entries(spec.phases);

  if (dryRun) {
    console.log(
      `[dry-run] Zone: ${spec.zone_name} (plan: ${spec.plan}, mode: ${p0Only ? 'P0 only' : 'P0 + P1'})`,
    );
    for (const [phase, config] of phaseEntries) {
      const selected = selectManagedRules(config.rules, { p0Only });
      console.log(
        `\nPhase: ${phase} (${selected.length}/${config.free_plan_max_rules} Free-plan slots)`,
      );
      for (const rule of selected) {
        console.log(`  - [${rule.ref}] action=${rule.action}`);
        console.log(`    description: ${rule.description}`);
        console.log(`    expression:  ${rule.expression}`);
        if (rule.ratelimit) {
          console.log(`    ratelimit:   ${JSON.stringify(rule.ratelimit)}`);
        }
      }
    }
    return;
  }

  const token = process.env.CLOUDFLARE_API_TOKEN?.trim();
  if (!token) {
    console.error(
      'ERROR: CLOUDFLARE_API_TOKEN is required for --apply (needs Zone:Read + Zone WAF/Firewall Services:Edit).',
    );
    process.exit(1);
  }

  const zoneId = await resolveZoneId(token, spec.zone_name);
  console.log(`Resolved zone ${spec.zone_name} (${zoneId})`);

  for (const [phase, config] of phaseEntries) {
    const existing = await fetchEntrypointRules(token, zoneId, phase);
    const managed = selectManagedRules(config.rules, { p0Only });
    const merged = mergePhaseRules(existing, managed);
    if (merged.length > config.free_plan_max_rules) {
      throw new Error(
        `Phase ${phase} would have ${merged.length} rules, exceeding Free-plan limit (${config.free_plan_max_rules}).`,
      );
    }
    const updated = await putEntrypointRules(token, zoneId, phase, merged);
    console.log(
      `Updated phase ${phase}: ${updated.rules?.length ?? merged.length} total rules (${managed.length} managed).`,
    );
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(err instanceof Error ? err.message : String(err));
    process.exit(1);
  });
}
