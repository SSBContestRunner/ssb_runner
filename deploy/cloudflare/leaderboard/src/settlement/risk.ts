// Risk scoring evaluated BEFORE any run write; thresholds come only from read-only
// config. Empty flags => verified; non-empty flags => quarantined.

import type { AppConfig, RiskThresholds } from '../config.ts';
import { dbFirst } from '../db/client.ts';
import type { PlayerRow, TicketRow } from '../domain/models.ts';
import type {
  AnswerEvent,
  ScoreResult,
  ServedEvent,
} from '../protocol/scoring.ts';
import type { D1Database } from '../types.ts';

export interface RiskMetrics {
  wallClockMs: number;
  servedCount: number;
  answerCount: number;
  observedSpanMs: number;
  observedAnswerRatePerMin: number | null;
  accuracy: number;
  accuracyTimesSpeed: number | null;
  skipRate: number;
  answerCoverage: number;
  burstFraction: number | null;
  recentAbandons: number;
  rapidCallsignChange: boolean;
}

export interface RiskEvaluation {
  status: 'verified' | 'quarantined';
  riskScore: number;
  riskFlags: string[];
  metrics: RiskMetrics;
  thresholds: RiskThresholds;
}

export async function evaluateRisk(
  db: D1Database,
  config: AppConfig,
  player: PlayerRow,
  ticket: TicketRow,
  served: ServedEvent[],
  answers: AnswerEvent[],
  score: ScoreResult,
  startedAt: number,
  now: number,
): Promise<RiskEvaluation> {
  const thresholds = config.risk;
  const first = served[0];
  const last = served[served.length - 1];
  const spanMs = first && last ? Math.max(0, last.atMs - first.atMs) : 0;
  const observedRate = spanMs > 0 ? answers.length / (spanMs / 60_000) : null;
  const accuracy =
    answers.length > 0 ? score.verifiedQsoCount / answers.length : 0;
  const accuracyTimesSpeed =
    observedRate !== null ? accuracy * observedRate : null;
  const skipRate = served.length > 0 ? 1 - answers.length / served.length : 0;
  const coverage = served.length > 0 ? answers.length / served.length : 0;
  let burstFraction: number | null = null;
  if (spanMs > 0 && first && answers.length > 0) {
    const burstWindow = spanMs * 0.1;
    let burstCount = 0;
    for (const answer of answers) {
      if (answer.atMs - first.atMs <= burstWindow) burstCount += 1;
    }
    burstFraction = burstCount / answers.length;
  }
  const abandonRow = await dbFirst<{ cnt: number }>(
    db,
    `SELECT COUNT(*) AS cnt FROM tickets
     WHERE player_id = ? AND status = 'consumed' AND consumed_reason = 'abandoned'
       AND consumed_at IS NOT NULL AND consumed_at >= ?`,
    player.id,
    now - 86_400_000,
  );
  const recentAbandons = abandonRow?.cnt ?? 0;
  const rapidCallsignChange =
    thresholds.rapidCallsignChangeWindowMs > 0 &&
    player.callsign_changed_at !== null &&
    now - player.callsign_changed_at < thresholds.rapidCallsignChangeWindowMs;

  const flags: string[] = [];
  if (observedRate !== null && observedRate > thresholds.maxAnswersPerMinute) {
    flags.push('high_answer_rate');
  }
  if (
    accuracyTimesSpeed !== null &&
    accuracyTimesSpeed > thresholds.maxAccuracyTimesSpeed
  ) {
    flags.push('high_accuracy_speed');
  }
  if (skipRate > thresholds.maxSkipRate) flags.push('high_skip_rate');
  if (coverage < thresholds.minAnswerCoverage) {
    flags.push('low_answer_coverage');
  }
  if (burstFraction !== null && burstFraction > thresholds.maxBurstFraction) {
    flags.push('answer_burst');
  }
  if (recentAbandons > thresholds.maxRecentAbandons) {
    flags.push('recent_abandons');
  }
  if (rapidCallsignChange) flags.push('rapid_callsign_change');

  const metrics: RiskMetrics = {
    wallClockMs: now - startedAt,
    servedCount: served.length,
    answerCount: answers.length,
    observedSpanMs: spanMs,
    observedAnswerRatePerMin: observedRate,
    accuracy,
    accuracyTimesSpeed,
    skipRate,
    answerCoverage: coverage,
    burstFraction,
    recentAbandons,
    rapidCallsignChange,
  };
  const riskScore = flags.length;
  return {
    status: flags.length > 0 ? 'quarantined' : 'verified',
    riskScore,
    riskFlags: flags,
    metrics,
    thresholds,
  };
}
