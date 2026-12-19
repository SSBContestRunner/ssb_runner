// Runtime flag overrides stored in D1 runtime_flags, merged over read-only config.

import type { AppConfig } from '../config.ts';
import { dbAll, dbRun } from '../db/client.ts';
import { type EffectiveFlags, FLAG_KEYS } from '../http/runtime.ts';
import type { D1Database } from '../types.ts';

function parseBoolString(value: string, fallback: boolean): boolean {
  if (value === 'true') return true;
  if (value === 'false') return false;
  return fallback;
}

export async function loadRuntimeFlagMap(
  db: D1Database,
): Promise<Map<string, string>> {
  const rows = await dbAll<{ key: string; value: string }>(
    db,
    'SELECT key, value FROM runtime_flags',
  );
  const map = new Map<string, string>();
  for (const row of rows) map.set(row.key, row.value);
  return map;
}

export async function loadEffectiveFlags(
  db: D1Database,
  config: AppConfig,
): Promise<EffectiveFlags> {
  const map = await loadRuntimeFlagMap(db);
  return {
    registration: parseBoolString(
      map.get(FLAG_KEYS.enable_registration) ?? '',
      config.flags.registration,
    ),
    issue: parseBoolString(
      map.get(FLAG_KEYS.enable_issue) ?? '',
      config.flags.issue,
    ),
    submit: parseBoolString(
      map.get(FLAG_KEYS.enable_submit) ?? '',
      config.flags.submit,
    ),
    publicLeaderboard: parseBoolString(
      map.get(FLAG_KEYS.enable_public_leaderboard) ?? '',
      config.flags.publicLeaderboard,
    ),
    readonly: parseBoolString(
      map.get(FLAG_KEYS.readonly_mode) ?? '',
      config.flags.readonly,
    ),
    incidentStopSubmit: parseBoolString(
      map.get('incident_stop_submit') ?? '',
      false,
    ),
  };
}

export async function setRuntimeFlag(
  db: D1Database,
  key: string,
  value: boolean | string,
  now: number,
  updatedBy: string,
): Promise<void> {
  const raw = typeof value === 'boolean' ? (value ? 'true' : 'false') : value;
  await dbRun(
    db,
    `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
    key,
    raw,
    now,
    updatedBy,
  );
}

export async function isReadonlyFrozen(
  db: D1Database,
  config: AppConfig,
): Promise<boolean> {
  const flags = await loadEffectiveFlags(db, config);
  return flags.readonly;
}
