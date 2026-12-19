// Single shared callsign binding validation (register / change / claim) and
// 90-day callsign tombstone helpers. Tombstones store only HMAC(secret, name_norm).

import type { AppConfig } from '../config.ts';
import { dbFirst } from '../db/client.ts';
import { resolveContinent } from '../domain/continent.ts';
import { normalizeCallsign } from '../protocol/callsign.ts';
import type { Continent } from '../protocol/constants.ts';
import { hmacSha256Hex } from '../protocol/crypto.ts';
import type { D1Database } from '../types.ts';

export const TOMBSTONE_RETENTION_MS = 90 * 86_400_000;
export const CALLSIGN_CHANGE_COOLDOWN_MS = 7 * 86_400_000;

export async function callsignTombstoneHmac(
  config: AppConfig,
  nameNorm: string,
  keyVersion: number = config.tombstoneKeyVersion,
): Promise<string> {
  return hmacSha256Hex(
    config.serverSecret,
    `lb:v1:tombstone:v${keyVersion}\n${nameNorm}`,
  );
}

export type CallsignCheckResult =
  | {
      ok: true;
      normalized: string;
      continent: Continent;
      tombstoneHmac: string;
    }
  | {
      ok: false;
      reason: 'invalid' | 'tombstoned' | 'taken' | 'continent_unknown';
    };

/**
 * Validates a callsign for binding across registration, change and claim paths.
 * options.excludePlayerId excludes the current holder (used for change/claim checks).
 */
export async function validateCallsignBinding(
  db: D1Database,
  config: AppConfig,
  now: number,
  rawCallsign: unknown,
  options: {
    excludePlayerId?: string;
    checkTombstone?: boolean;
    checkUnique?: boolean;
    requireContinent?: boolean;
  } = {},
): Promise<CallsignCheckResult> {
  const normalized = normalizeCallsign(rawCallsign);
  if (!normalized.ok) return { ok: false, reason: 'invalid' };
  const callsign = normalized.normalized;
  const continent = resolveContinent(callsign);
  if (options.requireContinent !== false && continent === null) {
    return { ok: false, reason: 'continent_unknown' };
  }
  const tombstoneHmac = await callsignTombstoneHmac(config, callsign);
  if (options.checkTombstone !== false) {
    const tombstone = await dbFirst<{ name_hmac: string }>(
      db,
      'SELECT name_hmac FROM deleted_callsigns WHERE name_hmac = ? AND purge_after > ?',
      tombstoneHmac,
      now,
    );
    if (tombstone) return { ok: false, reason: 'tombstoned' };
  }
  if (options.checkUnique !== false) {
    const existing = await dbFirst<{ id: string }>(
      db,
      'SELECT id FROM players WHERE name_norm = ?',
      callsign,
    );
    if (existing && existing.id !== options.excludePlayerId) {
      return { ok: false, reason: 'taken' };
    }
  }
  return {
    ok: true,
    normalized: callsign,
    continent: continent ?? 'AS',
    tombstoneHmac,
  };
}

/** Appendix-style tombstone write statement used in D1 batches. */
export function tombstoneInsertStatement(
  nameHmac: string,
  keyVersion: number,
  source: 'change_callsign' | 'delete' | 'admin' | 'claim',
  now: number,
): { sql: string; params: unknown[] } {
  return {
    sql: `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
          VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(name_hmac) DO UPDATE SET
            key_version = excluded.key_version,
            source = excluded.source,
            deleted_at = excluded.deleted_at,
            purge_after = excluded.purge_after`,
    params: [nameHmac, keyVersion, source, now, now + TOMBSTONE_RETENTION_MS],
  };
}

export function tombstoneDeleteStatement(nameHmac: string): {
  sql: string;
  params: unknown[];
} {
  return {
    sql: 'DELETE FROM deleted_callsigns WHERE name_hmac = ?',
    params: [nameHmac],
  };
}
