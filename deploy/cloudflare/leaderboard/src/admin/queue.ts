// Quarantine queue SLA helpers and top-10 sampling report.

import type { AppConfig } from '../config.ts';
import { dbAll, dbBatch, dbRun, stmt } from '../db/client.ts';
import { auditInsertStatement } from '../domain/audit.ts';
import {
  monthWindowKey,
  weekWindowKey,
  windowBounds,
} from '../protocol/board.ts';
import type { D1Database } from '../types.ts';

export const FIRST_REVIEW_SLA_MS = 7 * 86_400_000;
export const CLOSE_UNRESOLVED_SLA_MS = 30 * 86_400_000;

export interface QuarantineQueueItem {
  runId: string;
  riskScore: number | null;
  riskFlags: string[];
  quarantinedAt: number;
  firstReviewDueAt: number;
  closeUnresolvedAt: number;
  firstReviewOverdue: boolean;
  closeUnresolvedDue: boolean;
  reviewAction: string | null;
  status: string;
}

export async function computeQuarantineQueue(
  db: D1Database,
  now: number,
  options: { includeClosed?: boolean } = {},
): Promise<QuarantineQueueItem[]> {
  const rows = await dbAll<{
    id: string;
    status: string;
    risk_score: number | null;
    risk_flags: string | null;
    quarantined_at: number | null;
    review_action: string | null;
  }>(
    db,
    `SELECT id, status, risk_score, risk_flags, quarantined_at, review_action
     FROM runs WHERE status = 'quarantined'
     ORDER BY COALESCE(risk_score, 0) DESC, COALESCE(quarantined_at, 0) ASC, id ASC`,
  );
  const items: QuarantineQueueItem[] = [];
  for (const row of rows) {
    if (!options.includeClosed && row.review_action === 'closed_unresolved') {
      continue;
    }
    const quarantinedAt = row.quarantined_at ?? 0;
    const firstReviewDueAt = quarantinedAt + FIRST_REVIEW_SLA_MS;
    const closeUnresolvedAt = quarantinedAt + CLOSE_UNRESOLVED_SLA_MS;
    let flags: string[] = [];
    if (row.risk_flags) {
      try {
        const parsed = JSON.parse(row.risk_flags) as unknown;
        if (Array.isArray(parsed)) {
          flags = parsed.filter((v): v is string => typeof v === 'string');
        }
      } catch {
        flags = [];
      }
    }
    items.push({
      runId: row.id,
      riskScore: row.risk_score,
      riskFlags: flags,
      quarantinedAt,
      firstReviewDueAt,
      closeUnresolvedAt,
      firstReviewOverdue: now >= firstReviewDueAt,
      closeUnresolvedDue: now >= closeUnresolvedAt,
      reviewAction: row.review_action,
      status: row.status,
    });
  }
  return items;
}

/** Closes quarantined runs with no conclusion 30 days after quarantine (stays quarantined). */
export async function closeUnresolvedQuarantine(
  db: D1Database,
  now: number,
): Promise<number> {
  const cutoff = now - CLOSE_UNRESOLVED_SLA_MS;
  const rows = await dbAll<{ id: string }>(
    db,
    `SELECT id FROM runs
     WHERE status = 'quarantined' AND review_action IS NULL
       AND quarantined_at IS NOT NULL AND quarantined_at <= ?`,
    cutoff,
  );
  if (rows.length === 0) return 0;
  const statements = rows.map((row) =>
    stmt(
      `UPDATE runs SET review_action = 'closed_unresolved', reviewed_at = ?, review_note = 'auto_closed_unresolved'
       WHERE id = ? AND status = 'quarantined' AND review_action IS NULL`,
      now,
      row.id,
    ),
  );
  statements.push(
    auditInsertStatement(now, {
      actor: 'system',
      action: 'quarantine_close_unresolved',
      target: 'system',
      after: { closed: rows.length },
      reason: '30_day_sla',
    }),
  );
  await dbBatch(db, statements);
  return rows.length;
}

export interface SamplingReport {
  generatedAt: number;
  windows: string[];
  boardKeys: string[];
  sampledRunIds: string[];
  perWindow: Record<string, number>;
  coverage: {
    sampled: number;
    totalEligibleTopEntries: number;
    ratio: number;
  };
}

const RUN_ORDER = `r.verified_score DESC, r.verified_qso_count DESC,
  (r.verified_qso_count * 1.0 / r.duration_seconds) DESC,
  r.ended_at ASC, r.id ASC`;

/**
 * Daily UTC top-10 sampling across all / current week / current month, deduped by
 * runId. Uses runs directly (admin-only, off the public read path).
 */
export async function generateTop10Sampling(
  db: D1Database,
  config: AppConfig,
  dayStartMs: number,
  now: number = dayStartMs,
): Promise<SamplingReport> {
  const v = config.versions;
  const boardKeys = await dbAll<{ board_key: string }>(
    db,
    'SELECT DISTINCT board_key FROM runs',
  );
  const windows = ['all', weekWindowKey(now), monthWindowKey(now)];
  const sampled = new Set<string>();
  const perWindow: Record<string, number> = {};
  let totalTopEntries = 0;
  for (const boardRow of boardKeys) {
    for (const windowKey of windows) {
      const bounds = windowBounds(windowKey);
      const windowSql = bounds ? 'AND r.ended_at >= ? AND r.ended_at < ?' : '';
      const params: unknown[] = [
        boardRow.board_key,
        v.contestId,
        v.modeId,
        v.difficultyId,
        v.rulesetVersion,
        v.contentVersion,
        v.generatorVersion,
        v.seedPoolVersion,
      ];
      if (bounds) params.push(bounds.startMs, bounds.endMs);
      params.push(10);
      const rows = await dbAll<{ id: string }>(
        db,
        `SELECT r.id FROM runs r
         JOIN players p ON p.id = r.player_id
         WHERE r.board_key = ?
           AND r.contest_id = ? AND r.mode_id = ? AND r.difficulty_id = ?
           AND r.ruleset_version = ? AND r.content_version = ? AND r.generator_version = ? AND r.seed_pool_version = ?
           AND r.status = 'verified' AND r.visibility = 'public'
           AND p.status = 'active' AND r.leaderboard_eligible = 1
           AND r.verified_qso_count > 0 AND r.ended_at IS NOT NULL
           ${windowSql}
         ORDER BY ${RUN_ORDER}
         LIMIT ?`,
        ...params,
      );
      totalTopEntries += rows.length;
      perWindow[windowKey] = (perWindow[windowKey] ?? 0) + rows.length;
      for (const row of rows) sampled.add(row.id);
    }
  }
  void dayStartMs;
  const sampledRunIds = [...sampled].sort();
  return {
    generatedAt: now,
    windows,
    boardKeys: boardKeys.map((b) => b.board_key),
    sampledRunIds,
    perWindow,
    coverage: {
      sampled: sampledRunIds.length,
      totalEligibleTopEntries: totalTopEntries,
      ratio: totalTopEntries === 0 ? 1 : sampledRunIds.length / totalTopEntries,
    },
  };
}
