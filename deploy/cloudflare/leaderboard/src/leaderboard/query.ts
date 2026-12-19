// Public leaderboard and /mine read paths (Protocol v1 §7, §9.2).

import type { AppConfig } from '../config.ts';
import { dbAll, dbFirst } from '../db/client.ts';
import { loadEffectiveFlags } from '../domain/flags.ts';
import { requireAuth } from '../http/auth.ts';
import { jsonResponse, ProblemError, problem } from '../http/problem.ts';
import { checkRateLimit } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { computeBoardKey, isValidWindowKey } from '../protocol/board.ts';
import {
  base64UrlDecode,
  base64UrlEncode,
  sha256Hex,
} from '../protocol/crypto.ts';
import type { D1Database } from '../types.ts';
import { parseStrictJson } from '../util/strictJson.ts';

export interface BoardQuery {
  boardKey: string;
  windowKey: string;
  limit: number;
  cursorOffset: number | null;
  cursor: {
    boardTotal: number;
    bestQso: number;
    bestRate: number;
    bestEnd: number;
    bestRunId: string;
  } | null;
}

const ALLOWED_PARAMS = new Set([
  'contestId',
  'modeId',
  'difficultyId',
  'durationBucket',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
  'window',
  'limit',
  'cursor',
]);

const DIMENSION_PARAMS = [
  'contestId',
  'modeId',
  'difficultyId',
  'durationBucket',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
] as const;

function invalidQuery(detail: string): never {
  throw new ProblemError(400, 'invalid_query', { detail });
}

function parseIntParam(raw: string, min: number, max: number): number {
  if (!/^[0-9]+$/.test(raw)) invalidQuery('numeric parameter invalid');
  const value = Number(raw);
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    invalidQuery('numeric parameter out of range');
  }
  return value;
}

function decodeCursor(raw: string): {
  boardKey: string;
  windowKey: string;
  offset: number;
  boardTotal: number;
  bestQso: number;
  bestRate: number;
  bestEnd: number;
  bestRunId: string;
} {
  let parsed: unknown;
  try {
    const bytes = base64UrlDecode(raw);
    parsed = parseStrictJson(new TextDecoder().decode(bytes));
  } catch {
    invalidQuery('cursor invalid');
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    invalidQuery('cursor invalid');
  }
  const record = parsed as Record<string, unknown>;
  const keys = [
    'v',
    'boardKey',
    'windowKey',
    'offset',
    'boardTotal',
    'bestQso',
    'bestRate',
    'bestEnd',
    'bestRunId',
  ];
  if (
    Object.keys(record).length !== keys.length ||
    keys.some((k) => !(k in record))
  ) {
    invalidQuery('cursor invalid');
  }
  if (
    record.v !== 1 ||
    typeof record.boardKey !== 'string' ||
    typeof record.windowKey !== 'string' ||
    typeof record.offset !== 'number' ||
    !Number.isSafeInteger(record.offset) ||
    record.offset < 0 ||
    typeof record.boardTotal !== 'number' ||
    !Number.isSafeInteger(record.boardTotal) ||
    typeof record.bestQso !== 'number' ||
    !Number.isSafeInteger(record.bestQso) ||
    typeof record.bestRate !== 'number' ||
    !Number.isFinite(record.bestRate) ||
    typeof record.bestEnd !== 'number' ||
    !Number.isSafeInteger(record.bestEnd) ||
    typeof record.bestRunId !== 'string'
  ) {
    invalidQuery('cursor invalid');
  }
  return {
    boardKey: record.boardKey,
    windowKey: record.windowKey,
    offset: record.offset,
    boardTotal: record.boardTotal,
    bestQso: record.bestQso,
    bestRate: record.bestRate,
    bestEnd: record.bestEnd,
    bestRunId: record.bestRunId,
  };
}

export async function parseBoardQuery(url: URL): Promise<BoardQuery> {
  const params = url.searchParams;
  for (const key of params.keys()) {
    if (!ALLOWED_PARAMS.has(key)) invalidQuery('unknown parameter');
    if (params.getAll(key).length > 1) invalidQuery('duplicate parameter');
  }
  const values: Record<string, string> = {};
  for (const key of DIMENSION_PARAMS) {
    const value = params.get(key);
    if (value === null || value.length === 0 || value.length > 64) {
      invalidQuery(`missing ${key}`);
    }
    if (!/^[A-Za-z0-9._:-]+$/.test(value)) invalidQuery(`invalid ${key}`);
    values[key] = value;
  }
  const durationBucket = values.durationBucket ?? '';
  if (!/^[0-9]+s$/.test(durationBucket)) {
    invalidQuery('invalid durationBucket');
  }
  const rulesetVersion = parseIntParam(
    values.rulesetVersion ?? '',
    1,
    1_000_000,
  );
  const generatorVersion = parseIntParam(
    values.generatorVersion ?? '',
    1,
    1_000_000,
  );
  const seedPoolVersion = parseIntParam(
    values.seedPoolVersion ?? '',
    1,
    1_000_000,
  );
  const windowKey = params.get('window') ?? 'all';
  if (!isValidWindowKey(windowKey)) invalidQuery('invalid window');
  const limitRaw = params.get('limit');
  const limit = limitRaw === null ? 20 : parseIntParam(limitRaw, 1, 100);
  const cursorRaw = params.get('cursor');
  const boardKey = await computeBoardKey({
    contestId: values.contestId ?? '',
    modeId: values.modeId ?? '',
    difficultyId: values.difficultyId ?? '',
    durationBucket,
    rulesetVersion,
    contentVersion: values.contentVersion ?? '',
    generatorVersion,
    seedPoolVersion,
  });
  let cursor: BoardQuery['cursor'] = null;
  let cursorOffset: number | null = null;
  if (cursorRaw !== null && cursorRaw.length > 0) {
    const decoded = decodeCursor(cursorRaw);
    if (decoded.boardKey !== boardKey || decoded.windowKey !== windowKey) {
      invalidQuery('cursor mismatch');
    }
    cursor = {
      boardTotal: decoded.boardTotal,
      bestQso: decoded.bestQso,
      bestRate: decoded.bestRate,
      bestEnd: decoded.bestEnd,
      bestRunId: decoded.bestRunId,
    };
    cursorOffset = decoded.offset;
  }
  return { boardKey, windowKey, limit, cursorOffset, cursor };
}

interface LeaderboardRow {
  player_id: string;
  run_count: number;
  board_total: number;
  board_score: number | null;
  best_qso: number | null;
  best_rate: number | null;
  best_end: number | null;
  best_run_id: string | null;
  public_id: string;
  display_name: string | null;
  station_callsign: string | null;
  callsign_verified: number;
  station_continent: string | null;
  hide_callsign: number;
}

function keysetAfterClause(cursor: NonNullable<BoardQuery['cursor']>): {
  sql: string;
  params: unknown[];
} {
  return {
    sql: `(
      pbs.board_total < ?
      OR (pbs.board_total = ? AND pbs.best_qso < ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate < ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate = ? AND pbs.best_end > ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate = ? AND pbs.best_end = ? AND pbs.best_run_id > ?)
    )`,
    params: [
      cursor.boardTotal,
      cursor.boardTotal,
      cursor.bestQso,
      cursor.boardTotal,
      cursor.bestQso,
      cursor.bestRate,
      cursor.boardTotal,
      cursor.bestQso,
      cursor.bestRate,
      cursor.bestEnd,
      cursor.boardTotal,
      cursor.bestQso,
      cursor.bestRate,
      cursor.bestEnd,
      cursor.bestRunId,
    ],
  };
}

function keysetAheadClause(row: {
  boardTotal: number;
  bestQso: number;
  bestRate: number;
  bestEnd: number;
  bestRunId: string;
}): { sql: string; params: unknown[] } {
  return {
    sql: `(
      pbs.board_total > ?
      OR (pbs.board_total = ? AND pbs.best_qso > ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate > ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate = ? AND pbs.best_end < ?)
      OR (pbs.board_total = ? AND pbs.best_qso = ? AND pbs.best_rate = ? AND pbs.best_end = ? AND pbs.best_run_id < ?)
    )`,
    params: [
      row.boardTotal,
      row.boardTotal,
      row.bestQso,
      row.boardTotal,
      row.bestQso,
      row.bestRate,
      row.boardTotal,
      row.bestQso,
      row.bestRate,
      row.bestEnd,
      row.boardTotal,
      row.bestQso,
      row.bestRate,
      row.bestEnd,
      row.bestRunId,
    ],
  };
}

function encodeCursor(
  query: BoardQuery,
  last: LeaderboardRow,
  offset: number,
): string {
  const payload = {
    v: 1,
    boardKey: query.boardKey,
    windowKey: query.windowKey,
    offset,
    boardTotal: last.board_total,
    bestQso: last.best_qso ?? 0,
    bestRate: last.best_rate ?? 0,
    bestEnd: last.best_end ?? 0,
    bestRunId: last.best_run_id ?? '',
  };
  return base64UrlEncode(new TextEncoder().encode(JSON.stringify(payload)));
}

export async function handlePublicLeaderboard(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const flags = await loadEffectiveFlags(runtime.db, runtime.config);
  if (flags.readonly && !runtime.config.flags.publicLeaderboard) {
    // Config read-only means closed unless the flag explicitly allows public reads.
  }
  if (!flags.publicLeaderboard) {
    throw new ProblemError(503, 'service_frozen');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'leaderboard',
    [{ kind: 'ip', value: runtime.ctx.ip }],
    runtime.now,
  );
  const url = new URL(request.url);
  const query = await parseBoardQuery(url);
  const epochRow = await dbFirst<{ epoch: number }>(
    runtime.db,
    'SELECT epoch FROM cache_epoch WHERE id = 1',
  );
  const epoch = epochRow?.epoch ?? 0;
  const cacheKey = await sha256Hex(
    JSON.stringify({
      boardKey: query.boardKey,
      windowKey: query.windowKey,
      limit: query.limit,
      cursor: query.cursor,
      offset: query.cursorOffset,
      epoch,
    }),
  );
  if (runtime.deps.cache) {
    const cached = runtime.deps.cache.get(cacheKey);
    if (cached !== undefined) {
      return jsonResponse(cached, 200);
    }
  }
  const cursorClause = query.cursor ? keysetAfterClause(query.cursor) : null;
  const filters = `pbs.board_key = ? AND pbs.window_key = ? AND pbs.run_count >= 3 AND p.status = 'active'`;
  const baseParams: unknown[] = [query.boardKey, query.windowKey];
  const whereSql = cursorClause
    ? `${filters} AND ${cursorClause.sql}`
    : filters;
  const rows = await dbAll<LeaderboardRow>(
    runtime.db,
    `SELECT pbs.player_id, pbs.run_count, pbs.board_total, pbs.board_score,
            pbs.best_qso, pbs.best_rate, pbs.best_end, pbs.best_run_id,
            p.public_id, p.display_name, p.station_callsign, p.callsign_verified,
            p.station_continent, p.hide_callsign
     FROM player_board_scores pbs
     JOIN players p ON p.id = pbs.player_id
     WHERE ${whereSql}
     ORDER BY pbs.board_total DESC, pbs.best_qso DESC, pbs.best_rate DESC,
              pbs.best_end ASC, pbs.best_run_id ASC
     LIMIT ?`,
    ...baseParams,
    ...(cursorClause ? cursorClause.params : []),
    query.limit + 1,
  );
  const totalRow = await dbFirst<{ cnt: number }>(
    runtime.db,
    `SELECT COUNT(*) AS cnt FROM player_board_scores pbs
     JOIN players p ON p.id = pbs.player_id
     WHERE ${filters}`,
    ...baseParams,
  );
  const total = totalRow?.cnt ?? 0;
  const hasMore = rows.length > query.limit;
  const pageRows = hasMore ? rows.slice(0, query.limit) : rows;
  const baseOffset = query.cursorOffset ?? 0;
  const entries = pageRows.map((row, index) => {
    const hidden = row.hide_callsign === 1;
    return {
      rank: baseOffset + index + 1,
      publicId: row.public_id,
      displayName: hidden ? null : row.display_name,
      callsign: hidden ? null : row.station_callsign,
      callsignVerified: row.callsign_verified === 1,
      continent: row.station_continent,
      runCount: row.run_count,
      boardTotal: row.board_total,
      boardScore: row.board_score ?? row.board_total / 3,
      bestQso: row.best_qso,
      bestRate: row.best_rate,
      bestEndedAt: row.best_end,
    };
  });
  const lastIncluded = pageRows[pageRows.length - 1];
  let nextCursor: string | null = null;
  if (hasMore && lastIncluded) {
    nextCursor = encodeCursor(
      query,
      lastIncluded,
      baseOffset + pageRows.length,
    );
  }
  const body = {
    boardKey: query.boardKey,
    windowKey: query.windowKey,
    total,
    nextCursor,
    entries,
  };
  if (runtime.deps.cache) {
    runtime.deps.cache.set(cacheKey, body, 30_000);
  }
  return jsonResponse(body, 200);
}

export async function handleMyLeaderboard(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  if (player.status === 'pending_deletion') {
    throw new ProblemError(403, 'account_pending_deletion');
  }
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'mine',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const url = new URL(request.url);
  const query = await parseBoardQuery(url);
  const totalRow = await dbFirst<{ cnt: number }>(
    runtime.db,
    `SELECT COUNT(*) AS cnt FROM player_board_scores pbs
     JOIN players p ON p.id = pbs.player_id
     WHERE pbs.board_key = ? AND pbs.window_key = ? AND pbs.run_count >= 3 AND p.status = 'active'`,
    query.boardKey,
    query.windowKey,
  );
  const total = totalRow?.cnt ?? 0;
  const row = await dbFirst<{
    run_count: number;
    board_total: number;
    board_score: number | null;
    best_qso: number | null;
    best_rate: number | null;
    best_end: number | null;
    best_run_id: string | null;
  }>(
    runtime.db,
    `SELECT run_count, board_total, board_score, best_qso, best_rate, best_end, best_run_id
     FROM player_board_scores WHERE player_id = ? AND board_key = ? AND window_key = ?`,
    player.id,
    query.boardKey,
    query.windowKey,
  );
  const ranked = Boolean(row && row.run_count >= 3);
  let rank: number | null = null;
  if (ranked && row) {
    const ahead = keysetAheadClause({
      boardTotal: row.board_total,
      bestQso: row.best_qso ?? 0,
      bestRate: row.best_rate ?? 0,
      bestEnd: row.best_end ?? 0,
      bestRunId: row.best_run_id ?? '',
    });
    const aheadRow = await dbFirst<{ cnt: number }>(
      runtime.db,
      `SELECT COUNT(*) AS cnt FROM player_board_scores pbs
       JOIN players p ON p.id = pbs.player_id
       WHERE pbs.board_key = ? AND pbs.window_key = ? AND pbs.run_count >= 3 AND p.status = 'active'
         AND ${ahead.sql}`,
      query.boardKey,
      query.windowKey,
      ...ahead.params,
    );
    rank = (aheadRow?.cnt ?? 0) + 1;
  }
  return jsonResponse({
    boardKey: query.boardKey,
    windowKey: query.windowKey,
    ranked,
    rank,
    total,
    runCount: row?.run_count ?? 0,
    boardTotal: row?.board_total ?? 0,
    boardScore: row?.board_score ?? null,
    bestQso: row?.best_qso ?? null,
    bestRate: row?.best_rate ?? null,
    bestEndedAt: row?.best_end ?? null,
  });
}
