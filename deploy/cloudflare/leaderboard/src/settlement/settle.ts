// Accepted/quarantined settlement: R2 detail already written, guarded D1 batch with
// run insert + ticket consume + canonical board recompute + cache epoch + outbox, then
// external settlement log confirmation.

import { dbBatch, dbFirst, type SqlStatement, stmt } from '../db/client.ts';
import type { PlayerRow, TicketRow } from '../domain/models.ts';
import { confirmOutboxRow, getOutboxByRunId } from '../domain/outbox.ts';
import { playerRefHmac } from '../domain/refs.ts';
import {
  jsonResponse,
  ProblemError,
  pendingResponse,
} from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import {
  bumpCacheEpochStatement,
  recomputeForEndedAt,
} from '../leaderboard/recompute.ts';
import { computeBoardKey } from '../protocol/board.ts';
import { normalizeCallsign, normalizeExchange } from '../protocol/callsign.ts';
import type { Pack } from '../protocol/pack.ts';
import type {
  AnswerEvent,
  ScoreResult,
  ServedEvent,
} from '../protocol/scoring.ts';
import {
  type DetailContent,
  detailKeyFor,
  writeDetailObject,
} from './details.ts';
import { buildRunInsert } from './reject.ts';
import type { RiskEvaluation } from './risk.ts';
import { deriveEventId, prepareOutbox } from './summary.ts';

export interface SettlementInput {
  ticket: TicketRow;
  player: PlayerRow;
  runId: string;
  payloadSha256: string;
  finishedAtMs: number;
  served: ServedEvent[];
  answers: AnswerEvent[];
  score: ScoreResult;
  risk: RiskEvaluation;
  pack: Pack;
  startedAt: number;
  boardKey: string;
}

export function resultBody(
  run: {
    id: string;
    initial_status: string;
    status: string;
    review_reason: string | null;
    verified_score: number | null;
    verified_qso_count: number | null;
    normalized_score: number | null;
    reject_reason: string | null;
  },
  duplicate: boolean,
): Record<string, unknown> {
  return {
    runId: run.id,
    initialStatus: run.initial_status,
    status: run.status,
    reviewReason: run.review_reason,
    verifiedScore: run.verified_score,
    verifiedQsoCount: run.verified_qso_count,
    normalizedScore: run.normalized_score,
    rejectReason: run.reject_reason,
    duplicate,
  };
}

function buildAcceptedGuard(
  ticket: TicketRow,
  playerId: string,
  runId: string,
  now: number,
): { sql: string; params: unknown[] } {
  return {
    sql: `EXISTS (
      SELECT 1 FROM tickets t JOIN players p ON p.id = t.player_id
      WHERE t.id = ? AND t.run_id = ? AND t.status = 'open'
        AND t.ledger_confirmed_at IS NOT NULL
        AND t.binding_version = ?
        AND t.expires_at IS NOT NULL AND t.expires_at >= ?
        AND p.status = 'active'
        AND p.binding_version = t.binding_version
        AND p.consent_version = ?
    )`,
    params: [
      ticket.id,
      runId,
      ticket.binding_version,
      now,
      ticket.consent_version,
    ],
  };
}

export async function settleAcceptedRun(
  runtime: AppRuntime,
  input: SettlementInput,
): Promise<Response> {
  const config = runtime.config;
  const now = runtime.now;
  const ticket = input.ticket;
  const player = input.player;
  const endedAt = input.startedAt + ticket.duration_seconds * 1000;
  const detailKey = detailKeyFor(input.runId, input.payloadSha256);
  const detailExpiresAt = now + config.detailsRetentionDays * 86_400_000;

  const normalizedAnswers = input.answers.map((answer) => {
    const callsign = normalizeCallsign(answer.callsign);
    const exchange = normalizeExchange(answer.exchange, ticket.contest_id);
    return {
      ordinal: answer.ordinal,
      atMs: answer.atMs,
      callsign: callsign.ok ? callsign.normalized : answer.callsign,
      exchange: exchange.ok ? exchange.normalized : answer.exchange,
    };
  });
  const detailContent: DetailContent = {
    schemaVersion: 1,
    runId: input.runId,
    finishedAtMs: input.finishedAtMs,
    served: input.served.map((s) => ({ ordinal: s.ordinal, atMs: s.atMs })),
    answers: normalizedAnswers,
    versions: {
      contentVersion: ticket.content_version,
      rulesetVersion: ticket.ruleset_version,
      generatorVersion: ticket.generator_version,
      seedPoolVersion: ticket.seed_pool_version,
      manifestVersion: ticket.manifest_version,
    },
    boardKey: input.boardKey,
    resultRef: input.runId,
  };

  // R2 detail write FIRST; failure => 503 not_committed without consuming ticket.
  await writeDetailObject(runtime, detailKey, detailContent);

  const eventId = await deriveEventId('settle', input.runId);
  const playerRef = await playerRefHmac(config, player.id);
  const riskFlagsJson = JSON.stringify(input.risk.riskFlags);
  const evidenceJson = JSON.stringify({
    metrics: input.risk.metrics,
    flags: input.risk.riskFlags,
    thresholds: input.risk.thresholds,
  });
  const summary = {
    eventType: 'accepted',
    httpStatus: 200,
    runId: input.runId,
    ticketId: ticket.id,
    playerId: player.id,
    playerRef,
    quotaDay: ticket.quota_day,
    packHash: ticket.pack_hash,
    boardKey: input.boardKey,
    bindingVersion: ticket.binding_version,
    consentVersion: ticket.consent_version,
    initialStatus: input.risk.status,
    status: input.risk.status,
    reviewReason: null,
    visibility: 'public',
    leaderboardEligible: 1,
    finishedAtMs: input.finishedAtMs,
    verifiedScore: input.score.verifiedScore,
    verifiedQsoCount: input.score.verifiedQsoCount,
    normalizedScore: input.score.normalizedScore,
    rawScore: null,
    servedCount: input.served.length,
    answerCount: input.answers.length,
    rejectReason: null,
    riskScore: input.risk.riskScore,
    riskFlags: riskFlagsJson,
    evidenceJson,
    startedAt: input.startedAt,
    endedAt,
    submittedAt: now,
    payloadSha256: input.payloadSha256,
    detailKey,
    detailExpiresAt,
    contestId: ticket.contest_id,
    modeId: ticket.mode_id,
    difficultyId: ticket.difficulty_id,
    durationSeconds: ticket.duration_seconds,
    stationCallsign: ticket.station_callsign,
    stationContinent: ticket.station_continent,
    accentId: ticket.accent_id,
    packObjectKey: ticket.pack_object_key,
    packLength: ticket.pack_length,
    maxScore: ticket.max_score,
    contentVersion: ticket.content_version,
    rulesetVersion: ticket.ruleset_version,
    generatorVersion: ticket.generator_version,
    seedPoolVersion: ticket.seed_pool_version,
    manifestVersion: ticket.manifest_version,
  };
  const prepared = await prepareOutbox(runtime, eventId, summary, now);

  const runRow: Record<string, unknown> = {
    id: input.runId,
    player_id: player.id,
    ticket_id: ticket.id,
    contest_id: ticket.contest_id,
    mode_id: ticket.mode_id,
    difficulty_id: ticket.difficulty_id,
    duration_seconds: ticket.duration_seconds,
    station_callsign: ticket.station_callsign,
    station_continent: ticket.station_continent,
    accent_id: ticket.accent_id,
    binding_version: ticket.binding_version,
    leaderboard_eligible: 1,
    initial_status: input.risk.status,
    status: input.risk.status,
    review_reason: null,
    visibility: 'public',
    finished_at_ms: input.finishedAtMs,
    verified_score: input.score.verifiedScore,
    verified_qso_count: input.score.verifiedQsoCount,
    raw_score: null,
    normalized_score: input.score.normalizedScore,
    served_count: input.served.length,
    answer_count: input.answers.length,
    pack_hash: ticket.pack_hash,
    pack_object_key: ticket.pack_object_key,
    pack_length: ticket.pack_length,
    max_score: ticket.max_score,
    content_version: ticket.content_version,
    ruleset_version: ticket.ruleset_version,
    generator_version: ticket.generator_version,
    seed_pool_version: ticket.seed_pool_version,
    manifest_version: ticket.manifest_version,
    board_key: input.boardKey,
    reject_reason: null,
    risk_score: input.risk.riskScore,
    risk_flags: riskFlagsJson,
    evidence_json: evidenceJson,
    quarantined_at: input.risk.status === 'quarantined' ? now : null,
    consent_version: ticket.consent_version,
    started_at: input.startedAt,
    ended_at: endedAt,
    submitted_at: now,
    payload_sha256: input.payloadSha256,
    detail_key: detailKey,
    detail_expires_at: detailExpiresAt,
  };
  const guard = buildAcceptedGuard(ticket, player.id, input.runId, now);
  const recompute = recomputeForEndedAt(
    player.id,
    input.boardKey,
    endedAt,
    now,
    { runId: input.runId },
  );
  const epochGuard = {
    sql: `EXISTS (SELECT 1 FROM runs WHERE id = ? AND status = 'verified' AND visibility = 'public' AND leaderboard_eligible = 1 AND verified_qso_count > 0) AND EXISTS (SELECT 1 FROM players WHERE id = ? AND status = 'active')`,
    params: [input.runId, player.id],
  };
  const statements: SqlStatement[] = [
    buildRunInsert(runRow, guard.sql, guard.params),
    stmt(
      `UPDATE tickets SET status = 'consumed', consumed_reason = 'submitted', consumed_at = ?
       WHERE id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
         AND binding_version = ?
         AND EXISTS (SELECT 1 FROM runs WHERE id = ? AND ticket_id = ? AND player_id = ?)`,
      now,
      ticket.id,
      ticket.binding_version,
      input.runId,
      ticket.id,
      player.id,
    ),
    ...recompute,
    bumpCacheEpochStatement(now, epochGuard),
    stmt(
      `INSERT INTO settlement_outbox
         (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
       SELECT ?, ?, ?, ?, ?, 'accepted', ?, NULL
       WHERE EXISTS (SELECT 1 FROM runs WHERE id = ? AND ticket_id = ? AND payload_sha256 = ?)
         AND EXISTS (SELECT 1 FROM tickets WHERE id = ? AND status = 'consumed' AND consumed_reason = 'submitted')
       ON CONFLICT(run_id) DO NOTHING`,
      input.runId,
      ticket.id,
      prepared.eventId,
      prepared.digest,
      prepared.encryptedSummary,
      now,
      input.runId,
      ticket.id,
      input.payloadSha256,
      ticket.id,
    ),
  ];

  let batchError: unknown = null;
  try {
    await dbBatch(runtime.db, statements);
  } catch (err) {
    batchError = err;
  }

  const run = await dbFirst<{
    id: string;
    player_id: string;
    ticket_id: string;
    payload_sha256: string;
    initial_status: string;
    status: string;
    review_reason: string | null;
    verified_score: number | null;
    verified_qso_count: number | null;
    normalized_score: number | null;
    reject_reason: string | null;
  }>(runtime.db, 'SELECT * FROM runs WHERE id = ?', input.runId);

  if (run) {
    if (run.player_id !== player.id) {
      throw new ProblemError(404, 'not_found');
    }
    if (run.payload_sha256 !== input.payloadSha256) {
      throw new ProblemError(409, 'run_payload_conflict');
    }
    const refreshedTicket = await dbFirst<TicketRow>(
      runtime.db,
      'SELECT * FROM tickets WHERE id = ?',
      ticket.id,
    );
    if (
      !refreshedTicket ||
      refreshedTicket.status !== 'consumed' ||
      refreshedTicket.consumed_reason !== 'submitted'
    ) {
      throw new ProblemError(503, 'outcome_unknown');
    }
    const outbox = await getOutboxByRunId(runtime, input.runId);
    if (!outbox) throw new ProblemError(503, 'outcome_unknown');
    const confirm = await confirmOutboxRow(runtime, outbox);
    if (confirm.status === 'confirmed') {
      return jsonResponse(resultBody(run, false), 200);
    }
    if (confirm.status === 'pending') return pendingResponse(30);
    throw new ProblemError(503, 'outcome_unknown');
  }

  if (batchError) {
    const refreshedTicket = await dbFirst<TicketRow>(
      runtime.db,
      'SELECT * FROM tickets WHERE id = ?',
      ticket.id,
    );
    if (!refreshedTicket) throw new ProblemError(503, 'not_committed');
    if (refreshedTicket.status === 'open') {
      throw new ProblemError(503, 'not_committed');
    }
    if (refreshedTicket.status === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    if (
      refreshedTicket.status === 'consumed' &&
      refreshedTicket.consumed_reason === 'abandoned'
    ) {
      throw new ProblemError(409, 'abandoned');
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  throw new ProblemError(503, 'outcome_unknown');
}
