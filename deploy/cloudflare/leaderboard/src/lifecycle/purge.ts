// Idempotent deletion purge job (stage 11 §5.3 matrix) and detail expiry cleanup.

import {
  dbAll,
  dbBatch,
  dbFirst,
  dbRun,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import { writeAudit } from '../domain/audit.ts';
import type { PlayerRow } from '../domain/models.ts';
import { appendSecurityEvent } from '../domain/securityLog.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { bumpCacheEpochStatement } from '../leaderboard/recompute.ts';
import { randomId } from '../protocol/crypto.ts';
import { callsignTombstoneHmac, TOMBSTONE_RETENTION_MS } from './callsign.ts';

export interface PurgeReport {
  purgedPlayers: number;
  failedPlayers: number;
  purgedTickets: number;
  purgedRuns: number;
  deletedDetails: number;
  tombstonesCreated: number;
  expiredTombstonesDeleted: number;
}

const REDACT_KEYS = new Set([
  'callsign',
  'stationCallsign',
  'displayName',
  'targetCallsign',
  'name',
]);

function sanitizeAuditValue(
  value: unknown,
  secrets: string[],
): { value: unknown; changed: boolean } {
  if (typeof value === 'string') {
    for (const secret of secrets) {
      if (
        secret.length >= 3 &&
        value.toLowerCase().includes(secret.toLowerCase())
      ) {
        return { value: '[redacted]', changed: true };
      }
    }
    return { value, changed: false };
  }
  if (Array.isArray(value)) {
    let changed = false;
    const out = value.map((item) => {
      const res = sanitizeAuditValue(item, secrets);
      if (res.changed) changed = true;
      return res.value;
    });
    return { value: out, changed };
  }
  if (value !== null && typeof value === 'object') {
    let changed = false;
    const out: Record<string, unknown> = {};
    for (const [key, item] of Object.entries(
      value as Record<string, unknown>,
    )) {
      if (REDACT_KEYS.has(key) && typeof item === 'string' && item.length > 0) {
        out[key] = '[redacted]';
        changed = true;
        continue;
      }
      const res = sanitizeAuditValue(item, secrets);
      if (res.changed) changed = true;
      out[key] = res.value;
    }
    return { value: out, changed };
  }
  return { value, changed: false };
}

async function sanitizeAuditRows(
  runtime: AppRuntime,
  player: PlayerRow,
  secrets: string[],
): Promise<void> {
  const rows = await dbAll<{
    id: string;
    target: string;
    before_json: string | null;
    after_json: string | null;
  }>(
    runtime.db,
    `SELECT id, target, before_json, after_json FROM admin_audit
     WHERE target = ? OR before_json LIKE ? OR after_json LIKE ?`,
    player.id,
    `%${player.station_callsign ?? player.id}%`,
    `%${player.station_callsign ?? player.id}%`,
  );
  for (const row of rows) {
    let before = row.before_json;
    let after = row.after_json;
    let changed = false;
    if (before !== null) {
      try {
        const parsed = JSON.parse(before) as unknown;
        const res = sanitizeAuditValue(parsed, secrets);
        if (res.changed) {
          before = JSON.stringify(res.value);
          changed = true;
        }
      } catch {
        // leave malformed audit JSON untouched
      }
    }
    if (after !== null) {
      try {
        const parsed = JSON.parse(after) as unknown;
        const res = sanitizeAuditValue(parsed, secrets);
        if (res.changed) {
          after = JSON.stringify(res.value);
          changed = true;
        }
      } catch {
        // leave malformed audit JSON untouched
      }
    }
    if (changed) {
      await dbRun(
        runtime.db,
        'UPDATE admin_audit SET before_json = ?, after_json = ? WHERE id = ?',
        before,
        after,
        row.id,
      );
    }
  }
}

export async function runPurge(
  runtime: AppRuntime,
  options: { now?: number } = {},
): Promise<PurgeReport> {
  const now = options.now ?? runtime.now;
  const report: PurgeReport = {
    purgedPlayers: 0,
    failedPlayers: 0,
    purgedTickets: 0,
    purgedRuns: 0,
    deletedDetails: 0,
    tombstonesCreated: 0,
    expiredTombstonesDeleted: 0,
  };
  const players = await dbAll<PlayerRow>(
    runtime.db,
    `SELECT * FROM players
     WHERE status = 'pending_deletion' AND purge_after IS NOT NULL AND purge_after <= ?
     ORDER BY purge_after ASC`,
    now,
  );
  for (const player of players) {
    try {
      const tickets = await dbAll<{ id: string; run_id: string }>(
        runtime.db,
        'SELECT id, run_id FROM tickets WHERE player_id = ?',
        player.id,
      );
      const runs = await dbAll<{ id: string; detail_key: string | null }>(
        runtime.db,
        'SELECT id, detail_key FROM runs WHERE player_id = ?',
        player.id,
      );
      const detailKeys = runs
        .map((r) => r.detail_key)
        .filter((k): k is string => typeof k === 'string' && k.length > 0);
      // Delete R2 detail objects first; failures leave the player pending for retry.
      for (const key of detailKeys) {
        await runtime.details.delete(key);
        report.deletedDetails += 1;
      }
      const secrets = [
        player.station_callsign ?? '',
        player.display_name ?? '',
      ].filter((s) => s.length > 0);
      await sanitizeAuditRows(runtime, player, secrets);

      const statements: SqlStatement[] = [];
      let towerHmac: string | null = null;
      if (player.station_callsign) {
        towerHmac = await callsignTombstoneHmac(
          runtime.config,
          player.name_norm ?? player.station_callsign,
        );
        statements.push(
          stmt(
            `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
             VALUES (?, ?, 'delete', ?, ?)
             ON CONFLICT(name_hmac) DO UPDATE SET
               key_version = excluded.key_version,
               source = excluded.source,
               deleted_at = excluded.deleted_at,
               purge_after = excluded.purge_after`,
            towerHmac,
            runtime.config.tombstoneKeyVersion,
            now,
            now + TOMBSTONE_RETENTION_MS,
          ),
        );
        report.tombstonesCreated += 1;
      }
      statements.push(
        stmt(
          `DELETE FROM settlement_outbox
           WHERE ticket_id IN (SELECT id FROM tickets WHERE player_id = ?)
              OR run_id IN (SELECT run_id FROM tickets WHERE player_id = ?)
              OR run_id IN (SELECT id FROM runs WHERE player_id = ?)`,
          player.id,
          player.id,
          player.id,
        ),
        stmt(
          `DELETE FROM submission_rejections
           WHERE ticket_id IN (SELECT id FROM tickets WHERE player_id = ?)
              OR run_id IN (SELECT run_id FROM tickets WHERE player_id = ?)`,
          player.id,
          player.id,
        ),
        stmt('DELETE FROM runs WHERE player_id = ?', player.id),
        stmt('DELETE FROM tickets WHERE player_id = ?', player.id),
        stmt('DELETE FROM player_board_scores WHERE player_id = ?', player.id),
        stmt(
          'DELETE FROM player_quota_high_water WHERE player_id = ?',
          player.id,
        ),
        stmt(
          'DELETE FROM ledger_issued_attempts WHERE player_id = ?',
          player.id,
        ),
        stmt(
          'DELETE FROM callsign_claims WHERE claimant_player_id = ? OR target_holder_player_id = ?',
          player.id,
          player.id,
        ),
        stmt(
          `DELETE FROM players WHERE id = ? AND status = 'pending_deletion' AND purge_after <= ?`,
          player.id,
          now,
        ),
        bumpCacheEpochStatement(now),
        {
          sql: `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
                VALUES (?, 'system', 'purge', ?, NULL, ?, ?, ?, ?)`,
          params: [
            randomId('aud_'),
            player.id,
            JSON.stringify({
              purged: true,
              tickets: tickets.length,
              runs: runs.length,
            }),
            'retention_expired',
            null,
            now,
          ],
        },
      );
      await dbBatch(runtime.db, statements);
      try {
        await appendSecurityEvent(runtime, {
          type: 'purge',
          playerId: player.id,
          state: 'purged',
          nameHmac: towerHmac ?? undefined,
        });
      } catch {
        // security log queue handles failures
      }
      report.purgedPlayers += 1;
      report.purgedTickets += tickets.length;
      report.purgedRuns += runs.length;
    } catch {
      report.failedPlayers += 1;
    }
  }
  const tombstoneDelete = await dbRun(
    runtime.db,
    'DELETE FROM deleted_callsigns WHERE purge_after <= ?',
    now,
  );
  const changes = tombstoneDelete.meta?.changes;
  report.expiredTombstonesDeleted = typeof changes === 'number' ? changes : 0;
  if (report.purgedPlayers > 0) {
    await writeAudit(runtime.db, now, {
      actor: 'system',
      action: 'purge_job',
      target: 'system',
      after: { purgedPlayers: report.purgedPlayers },
      reason: 'scheduled',
    });
  }
  return report;
}

export interface DetailExpiryReport {
  expired: number;
  failed: number;
}

/** Deletes private detail objects past retention; marks the run's detail_key null. */
export async function expireDetailObjects(
  runtime: AppRuntime,
  now: number = runtime.now,
): Promise<DetailExpiryReport> {
  const rows = await dbAll<{ id: string; detail_key: string }>(
    runtime.db,
    `SELECT id, detail_key FROM runs
     WHERE detail_key IS NOT NULL AND detail_expires_at IS NOT NULL AND detail_expires_at <= ?`,
    now,
  );
  let expired = 0;
  let failed = 0;
  for (const row of rows) {
    try {
      await runtime.details.delete(row.detail_key);
      await dbRun(
        runtime.db,
        'UPDATE runs SET detail_key = NULL WHERE id = ?',
        row.id,
      );
      expired += 1;
    } catch {
      failed += 1;
    }
  }
  return { expired, failed };
}
