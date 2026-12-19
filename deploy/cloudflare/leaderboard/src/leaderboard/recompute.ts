// Canonical set-based recompute of player_board_scores from runs (Protocol v1 §7).

import { dbAll, dbBatch, type SqlStatement, stmt } from '../db/client.ts';
import { windowBounds, windowKeysForEndedAt } from '../protocol/board.ts';
import type { D1Database } from '../types.ts';

export interface RecomputeGuard {
  /** Only run recompute when this run is verified, public, eligible and has QSOs. */
  runId: string;
}

interface WindowClause {
  sql: string;
  params: unknown[];
}

function windowClause(windowKey: string, alias = 'r'): WindowClause {
  const bounds = windowBounds(windowKey);
  if (!bounds) return { sql: '1 = 1', params: [] };
  return {
    sql: `${alias}.ended_at >= ? AND ${alias}.ended_at < ?`,
    params: [bounds.startMs, bounds.endMs],
  };
}

function guardClause(guard?: RecomputeGuard): WindowClause {
  if (!guard) return { sql: '1 = 1', params: [] };
  return {
    sql: `EXISTS (SELECT 1 FROM runs gr WHERE gr.id = ? AND gr.status = 'verified' AND gr.visibility = 'public' AND gr.leaderboard_eligible = 1 AND gr.verified_qso_count > 0)`,
    params: [guard.runId],
  };
}

export function recomputeWindowStatements(
  playerId: string,
  boardKey: string,
  windowKey: string,
  now: number,
  guard?: RecomputeGuard,
): SqlStatement[] {
  const wc = windowClause(windowKey);
  const gc = guardClause(guard);
  const deleteStmt = stmt(
    `DELETE FROM player_board_scores
     WHERE player_id = ? AND board_key = ? AND window_key = ?
       AND NOT EXISTS (
         SELECT 1 FROM runs r
         JOIN players p ON p.id = r.player_id
         WHERE r.player_id = ? AND r.board_key = ?
           AND r.status = 'verified' AND r.visibility = 'public'
           AND p.status = 'active' AND r.leaderboard_eligible = 1
           AND r.verified_qso_count > 0
           AND ${wc.sql} AND ${gc.sql}
       )`,
    playerId,
    boardKey,
    windowKey,
    playerId,
    boardKey,
    ...wc.params,
    ...gc.params,
  );
  const upsertStmt = stmt(
    `WITH eligible AS (
       SELECT r.id AS run_id,
              r.verified_score AS verified_score,
              r.verified_qso_count AS verified_qso_count,
              r.ended_at AS ended_at,
              (r.verified_qso_count * 3600.0 / r.duration_seconds) AS best_rate,
              ROW_NUMBER() OVER (
                ORDER BY r.verified_score DESC,
                         r.verified_qso_count DESC,
                         (r.verified_qso_count * 1.0 / r.duration_seconds) DESC,
                         r.ended_at ASC,
                         r.id ASC
              ) AS rn,
              COUNT(*) OVER () AS run_count
       FROM runs r
       JOIN players p ON p.id = r.player_id
       WHERE r.player_id = ?
         AND r.board_key = ?
         AND r.status = 'verified'
         AND r.visibility = 'public'
         AND p.status = 'active'
         AND r.leaderboard_eligible = 1
         AND r.verified_qso_count > 0
         AND ${wc.sql}
         AND ${gc.sql}
     )
     INSERT INTO player_board_scores (
       player_id, board_key, window_key, run_count,
       top1, top2, top3, board_total, board_score,
       best_qso, best_rate, best_end, best_run_id, updated_at
     )
     SELECT ?, ?, ?,
            MAX(run_count),
            MAX(CASE WHEN rn = 1 THEN verified_score END),
            MAX(CASE WHEN rn = 2 THEN verified_score END),
            MAX(CASE WHEN rn = 3 THEN verified_score END),
            COALESCE(SUM(CASE WHEN rn <= 3 THEN verified_score ELSE 0 END), 0),
            CAST(COALESCE(SUM(CASE WHEN rn <= 3 THEN verified_score ELSE 0 END), 0) AS REAL) / 3.0,
            MAX(CASE WHEN rn = 1 THEN verified_qso_count END),
            MAX(CASE WHEN rn = 1 THEN best_rate END),
            MAX(CASE WHEN rn = 1 THEN ended_at END),
            MAX(CASE WHEN rn = 1 THEN run_id END),
            ?
     FROM eligible
     HAVING COUNT(*) > 0
     ON CONFLICT(player_id, board_key, window_key) DO UPDATE SET
       run_count = excluded.run_count,
       top1 = excluded.top1,
       top2 = excluded.top2,
       top3 = excluded.top3,
       board_total = excluded.board_total,
       board_score = excluded.board_score,
       best_qso = excluded.best_qso,
       best_rate = excluded.best_rate,
       best_end = excluded.best_end,
       best_run_id = excluded.best_run_id,
       updated_at = excluded.updated_at`,
    playerId,
    boardKey,
    ...wc.params,
    ...gc.params,
    playerId,
    boardKey,
    windowKey,
    now,
  );
  return [deleteStmt, upsertStmt];
}

export function recomputeForEndedAt(
  playerId: string,
  boardKey: string,
  endedAt: number,
  now: number,
  guard?: RecomputeGuard,
): SqlStatement[] {
  const windows = windowKeysForEndedAt(endedAt);
  const statements: SqlStatement[] = [];
  for (const key of [windows.all, windows.week, windows.month]) {
    statements.push(
      ...recomputeWindowStatements(playerId, boardKey, key, now, guard),
    );
  }
  return statements;
}

export interface BoardWindowRef {
  boardKey: string;
  windowKey: string;
}

export async function collectPlayerBoardWindows(
  db: D1Database,
  playerId: string,
): Promise<BoardWindowRef[]> {
  const rows = await dbAll<{ board_key: string; ended_at: number | null }>(
    db,
    `SELECT DISTINCT board_key, ended_at FROM runs WHERE player_id = ?`,
    playerId,
  );
  const set = new Map<string, BoardWindowRef>();
  for (const row of rows) {
    const add = (windowKey: string) => {
      set.set(`${row.board_key}|${windowKey}`, {
        boardKey: row.board_key,
        windowKey,
      });
    };
    if (row.ended_at === null) continue;
    const windows = windowKeysForEndedAt(row.ended_at);
    add(windows.all);
    add(windows.week);
    add(windows.month);
  }
  return [...set.values()];
}

export async function computePlayerRecomputeStatements(
  db: D1Database,
  playerId: string,
  now: number,
  guard?: RecomputeGuard,
): Promise<SqlStatement[]> {
  const refs = await collectPlayerBoardWindows(db, playerId);
  const statements: SqlStatement[] = [];
  for (const ref of refs) {
    statements.push(
      ...recomputeWindowStatements(
        playerId,
        ref.boardKey,
        ref.windowKey,
        now,
        guard,
      ),
    );
  }
  return statements;
}

export function bumpCacheEpochStatement(
  now: number,
  guard?: { sql: string; params: unknown[] },
): SqlStatement {
  if (!guard) {
    return stmt(
      'UPDATE cache_epoch SET epoch = epoch + 1, updated_at = ? WHERE id = 1',
      now,
    );
  }
  return stmt(
    `UPDATE cache_epoch SET epoch = epoch + 1, updated_at = ? WHERE id = 1 AND (${guard.sql})`,
    now,
    ...guard.params,
  );
}

export async function readCacheEpoch(db: D1Database): Promise<number> {
  const row = await dbAll<{ epoch: number }>(
    db,
    'SELECT epoch FROM cache_epoch WHERE id = 1',
  );
  return row[0]?.epoch ?? 0;
}

export interface RebuildReport {
  statements: number;
  rowsAfter: number;
  windows: number;
}

/** Rebuilds every materialized row from runs; optionally wipes the table first. */
export async function rebuildAllBoards(
  db: D1Database,
  now: number,
  options: { wipe?: boolean } = {},
): Promise<RebuildReport> {
  if (options.wipe) {
    await dbBatch(db, [stmt('DELETE FROM player_board_scores')]);
  }
  const refs = await dbAll<{
    player_id: string;
    board_key: string;
    ended_at: number | null;
  }>(
    db,
    'SELECT DISTINCT player_id, board_key, ended_at FROM runs WHERE ended_at IS NOT NULL',
  );
  const map = new Map<
    string,
    { playerId: string; boardKey: string; windows: Set<string> }
  >();
  for (const row of refs) {
    if (row.ended_at === null) continue;
    const key = `${row.player_id}|${row.board_key}`;
    let entry = map.get(key);
    if (!entry) {
      entry = {
        playerId: row.player_id,
        boardKey: row.board_key,
        windows: new Set<string>(),
      };
      map.set(key, entry);
    }
    const windows = windowKeysForEndedAt(row.ended_at);
    entry.windows.add(windows.all);
    entry.windows.add(windows.week);
    entry.windows.add(windows.month);
  }
  const statements: SqlStatement[] = [];
  for (const entry of map.values()) {
    for (const windowKey of entry.windows) {
      statements.push(
        ...recomputeWindowStatements(
          entry.playerId,
          entry.boardKey,
          windowKey,
          now,
        ),
      );
    }
  }
  for (let i = 0; i < statements.length; i += 80) {
    await dbBatch(db, statements.slice(i, i + 80));
  }
  const countRow = await dbAll<{ cnt: number }>(
    db,
    'SELECT COUNT(*) AS cnt FROM player_board_scores',
  );
  return {
    statements: statements.length,
    rowsAfter: countRow[0]?.cnt ?? 0,
    windows: map.size,
  };
}

export interface BoardDiffs {
  diffs: Array<{
    playerId: string;
    boardKey: string;
    windowKey: string;
    before: string | null;
    after: string | null;
  }>;
  rowsBefore: number;
  rowsAfter: number;
}

interface ComparableRow {
  player_id: string;
  board_key: string;
  window_key: string;
  run_count: number;
  top1: number | null;
  top2: number | null;
  top3: number | null;
  board_total: number;
  board_score: number | null;
  best_qso: number | null;
  best_rate: number | null;
  best_end: number | null;
  best_run_id: string | null;
}

function rowSignature(row: ComparableRow | undefined): string | null {
  if (!row) return null;
  return JSON.stringify([
    row.run_count,
    row.top1,
    row.top2,
    row.top3,
    row.board_total,
    row.board_score,
    row.best_qso,
    row.best_rate,
    row.best_end,
    row.best_run_id,
  ]);
}

/** Rebuilds all boards and reports differences between before/after snapshots. */
export async function reconcileBoards(
  db: D1Database,
  now: number,
): Promise<BoardDiffs> {
  const before = await dbAll<ComparableRow>(
    db,
    'SELECT player_id, board_key, window_key, run_count, top1, top2, top3, board_total, board_score, best_qso, best_rate, best_end, best_run_id FROM player_board_scores',
  );
  const beforeMap = new Map<string, ComparableRow>();
  for (const row of before) {
    beforeMap.set(`${row.player_id}|${row.board_key}|${row.window_key}`, row);
  }
  await rebuildAllBoards(db, now, { wipe: true });
  await dbBatch(db, [bumpCacheEpochStatement(now)]);
  const after = await dbAll<ComparableRow>(
    db,
    'SELECT player_id, board_key, window_key, run_count, top1, top2, top3, board_total, board_score, best_qso, best_rate, best_end, best_run_id FROM player_board_scores',
  );
  const afterMap = new Map<string, ComparableRow>();
  for (const row of after) {
    afterMap.set(`${row.player_id}|${row.board_key}|${row.window_key}`, row);
  }
  const keys = new Set<string>([...beforeMap.keys(), ...afterMap.keys()]);
  const diffs: BoardDiffs['diffs'] = [];
  for (const key of keys) {
    const [playerId = '', boardKey = '', windowKey = ''] = key.split('|');
    const b = beforeMap.get(key);
    const a = afterMap.get(key);
    const bs = rowSignature(b);
    const as = rowSignature(a);
    if (bs !== as) {
      diffs.push({
        playerId,
        boardKey,
        windowKey,
        before: bs,
        after: as,
      });
    }
  }
  return { diffs, rowsBefore: before.length, rowsAfter: after.length };
}
