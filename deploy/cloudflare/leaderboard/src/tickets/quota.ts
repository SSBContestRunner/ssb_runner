// Lazy expiry, quota summary and current open ticket view (Protocol v1 §9.1/R12).

import type { AppConfig } from '../config.ts';
import { dbBatch, dbFirst, stmt } from '../db/client.ts';
import type { PlayerRow, TicketRow } from '../domain/models.ts';
import { dayKey, nextUtcMidnight } from '../protocol/board.ts';
import type { D1Database } from '../types.ts';

export async function lazyExpirePlayerTickets(
  db: D1Database,
  playerId: string,
  now: number,
  config: AppConfig,
): Promise<void> {
  await dbBatch(db, [
    stmt(
      `UPDATE tickets SET status = 'expired'
       WHERE player_id = ? AND status = 'open' AND ledger_confirmed_at IS NULL AND reservation_expires_at < ?`,
      playerId,
      now,
    ),
    stmt(
      `UPDATE tickets SET status = 'expired'
       WHERE player_id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
         AND started_at IS NULL AND issued_at IS NOT NULL AND issued_at + ? < ?`,
      playerId,
      config.startGraceMs,
      now,
    ),
    stmt(
      `UPDATE tickets SET status = 'expired'
       WHERE player_id = ? AND status = 'open' AND started_at IS NOT NULL
         AND expires_at IS NOT NULL AND expires_at < ?`,
      playerId,
      now,
    ),
  ]);
}

export interface TicketView {
  ticketId: string;
  runId: string;
  contestId: string;
  modeId: string;
  difficultyId: string;
  accentId: string;
  durationSeconds: number;
  stationCallsign: string;
  stationContinent: string;
  questionSeed: number | string;
  audioSeed: number | string;
  variantNonce: string;
  packHash: string;
  packLength: number;
  maxScore: number;
  manifestVersion: number;
  rulesetVersion: number;
  generatorVersion: number;
  contentVersion: string;
  seedPoolVersion: number;
  startGraceSeconds: number;
  submitGraceSeconds: number;
  issuedAt: number | null;
  expiresAt: number | null;
}

function seedValue(value: number | string): number | string {
  if (typeof value === 'number') return value;
  const asNumber = Number(value);
  if (Number.isSafeInteger(asNumber) && String(asNumber) === value) {
    return asNumber;
  }
  return value;
}

export function ticketView(row: TicketRow, config: AppConfig): TicketView {
  return {
    ticketId: row.id,
    runId: row.run_id,
    contestId: row.contest_id,
    modeId: row.mode_id,
    difficultyId: row.difficulty_id,
    accentId: row.accent_id,
    durationSeconds: row.duration_seconds,
    stationCallsign: row.station_callsign,
    stationContinent: row.station_continent,
    questionSeed: seedValue(row.question_seed),
    audioSeed: seedValue(row.audio_seed),
    variantNonce: row.variant_nonce,
    packHash: row.pack_hash,
    packLength: row.pack_length,
    maxScore: row.max_score,
    manifestVersion: row.manifest_version,
    rulesetVersion: row.ruleset_version,
    generatorVersion: row.generator_version,
    contentVersion: row.content_version,
    seedPoolVersion: row.seed_pool_version,
    startGraceSeconds: Math.floor(config.startGraceMs / 1000),
    submitGraceSeconds: Math.floor(config.submitGraceMs / 1000),
    issuedAt: row.issued_at,
    expiresAt: row.expires_at,
  };
}

export interface QuotaSummary {
  limit: number;
  used: number;
  remaining: number;
  resetsAt: number;
}

export function quotaLimitForPlayer(
  player: PlayerRow,
  config: AppConfig,
  now: number,
): number {
  const createdDay = dayKey(player.created_at);
  const today = dayKey(now);
  return createdDay === today ? config.newAccountQuota : config.dailyQuota;
}

export async function getQuotaSummary(
  db: D1Database,
  player: PlayerRow,
  config: AppConfig,
  now: number,
): Promise<QuotaSummary> {
  const today = dayKey(now);
  const countRow = await dbFirst<{ cnt: number }>(
    db,
    'SELECT COUNT(*) AS cnt FROM tickets WHERE player_id = ? AND quota_day = ?',
    player.id,
    today,
  );
  const highRow = await dbFirst<{ count: number }>(
    db,
    'SELECT count FROM player_quota_high_water WHERE player_id = ? AND utc_day = ?',
    player.id,
    today,
  );
  const used = Math.max(countRow?.cnt ?? 0, highRow?.count ?? 0);
  const limit = quotaLimitForPlayer(player, config, now);
  return {
    limit,
    used,
    remaining: Math.max(0, limit - used),
    resetsAt: nextUtcMidnight(now),
  };
}

export interface CurrentTicketView extends TicketView {
  status: string;
  startedAt: number | null;
}

export async function getCurrentTicketView(
  db: D1Database,
  playerId: string,
  config: AppConfig,
  now: number,
): Promise<CurrentTicketView | null> {
  const row = await dbFirst<TicketRow>(
    db,
    `SELECT * FROM tickets
     WHERE player_id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
     ORDER BY reserved_at DESC LIMIT 1`,
    playerId,
  );
  if (!row) return null;
  if (row.expires_at === null || row.expires_at < now) return null;
  if (row.started_at === null) {
    if (row.issued_at === null) return null;
    if (row.issued_at + config.startGraceMs < now) return null;
  }
  return {
    ...ticketView(row, config),
    status: row.status,
    startedAt: row.started_at,
  };
}
