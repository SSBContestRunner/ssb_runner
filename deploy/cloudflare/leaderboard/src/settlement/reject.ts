// Shared rejection primitives: semantic rejections write runs(status=rejected) with a
// valid payload hash; malformed exhaustion writes submission_rejections without any
// payload hash. Both consume the ticket and insert settlement_outbox in one guarded
// D1 batch.

import {
  changesOf,
  dbBatch,
  dbFirst,
  dbRun,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import type { OutboxRow, PlayerRow, TicketRow } from '../domain/models.ts';
import { confirmOutboxByTicketId } from '../domain/outbox.ts';
import { playerRefHmac } from '../domain/refs.ts';
import { ProblemError, pendingResponse } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { computeBoardKey } from '../protocol/board.ts';
import { deriveEventId, prepareOutbox } from './summary.ts';

export interface SemanticRejectInput {
  ticket: TicketRow;
  player: PlayerRow;
  payloadSha256: string;
  finishedAtMs: number;
  rejectReason: string;
  startedAt: number | null;
  endedAt: number | null;
  runId: string;
}

function runInsertColumns(): string[] {
  return [
    'id',
    'player_id',
    'ticket_id',
    'contest_id',
    'mode_id',
    'difficulty_id',
    'duration_seconds',
    'station_callsign',
    'station_continent',
    'accent_id',
    'binding_version',
    'leaderboard_eligible',
    'initial_status',
    'status',
    'review_reason',
    'visibility',
    'finished_at_ms',
    'verified_score',
    'verified_qso_count',
    'raw_score',
    'normalized_score',
    'served_count',
    'answer_count',
    'pack_hash',
    'pack_object_key',
    'pack_length',
    'max_score',
    'content_version',
    'ruleset_version',
    'generator_version',
    'seed_pool_version',
    'manifest_version',
    'board_key',
    'reject_reason',
    'risk_score',
    'risk_flags',
    'evidence_json',
    'quarantined_at',
    'consent_version',
    'started_at',
    'ended_at',
    'submitted_at',
    'payload_sha256',
    'detail_key',
    'detail_expires_at',
  ];
}

export function buildRunInsert(
  row: Record<string, unknown>,
  guardSql: string,
  guardParams: unknown[],
): SqlStatement {
  const columns = runInsertColumns();
  const placeholders = columns.map(() => '?').join(', ');
  const values = columns.map((column) => row[column] ?? null);
  return stmt(
    `INSERT INTO runs (${columns.join(', ')})
     SELECT ${placeholders}
     WHERE (${guardSql})
       AND NOT EXISTS (SELECT 1 FROM runs WHERE id = ?)`,
    ...values,
    ...guardParams,
    row.id as string,
  );
}

export function semanticRejectGuard(ticket: TicketRow): {
  sql: string;
  params: unknown[];
} {
  return {
    sql: `EXISTS (
      SELECT 1 FROM tickets t JOIN players p ON p.id = t.player_id
      WHERE t.id = ? AND t.run_id = ? AND t.status = 'open'
        AND t.ledger_confirmed_at IS NOT NULL
        AND t.binding_version = ? AND p.status = 'active'
        AND p.binding_version = t.binding_version
    )`,
    params: [ticket.id, ticket.run_id, ticket.binding_version],
  };
}

export async function rejectSemantic(
  runtime: AppRuntime,
  input: SemanticRejectInput,
): Promise<Response> {
  const config = runtime.config;
  const now = runtime.now;
  const ticket = input.ticket;
  const player = input.player;
  const boardKey = await computeBoardKey({
    contestId: ticket.contest_id,
    modeId: ticket.mode_id,
    difficultyId: ticket.difficulty_id,
    durationBucket: `${ticket.duration_seconds}s`,
    rulesetVersion: ticket.ruleset_version,
    contentVersion: ticket.content_version,
    generatorVersion: ticket.generator_version,
    seedPoolVersion: ticket.seed_pool_version,
  });
  const eventId = await deriveEventId('semantic_reject', input.runId);
  const playerRef = await playerRefHmac(config, player.id);
  const summary = {
    eventType: 'semantic_rejected',
    httpStatus: 422,
    runId: input.runId,
    ticketId: ticket.id,
    playerId: player.id,
    playerRef,
    quotaDay: ticket.quota_day,
    packHash: ticket.pack_hash,
    boardKey,
    bindingVersion: ticket.binding_version,
    consentVersion: ticket.consent_version,
    rejectReason: input.rejectReason,
    payloadSha256: input.payloadSha256,
    finishedAtMs: input.finishedAtMs,
    initialStatus: 'rejected',
    status: 'rejected',
    visibility: 'public',
    leaderboardEligible: 1,
    startedAt: input.startedAt,
    endedAt: input.endedAt,
    submittedAt: now,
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
  const guard = semanticRejectGuard(ticket);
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
    initial_status: 'rejected',
    status: 'rejected',
    review_reason: null,
    visibility: 'public',
    finished_at_ms: input.finishedAtMs,
    verified_score: null,
    verified_qso_count: null,
    raw_score: null,
    normalized_score: null,
    served_count: null,
    answer_count: null,
    pack_hash: ticket.pack_hash,
    pack_object_key: ticket.pack_object_key,
    pack_length: ticket.pack_length,
    max_score: ticket.max_score,
    content_version: ticket.content_version,
    ruleset_version: ticket.ruleset_version,
    generator_version: ticket.generator_version,
    seed_pool_version: ticket.seed_pool_version,
    manifest_version: ticket.manifest_version,
    board_key: boardKey,
    reject_reason: input.rejectReason,
    risk_score: null,
    risk_flags: null,
    evidence_json: null,
    quarantined_at: null,
    consent_version: ticket.consent_version,
    started_at: input.startedAt,
    ended_at: input.endedAt,
    submitted_at: now,
    payload_sha256: input.payloadSha256,
    detail_key: null,
    detail_expires_at: null,
  };
  const statements: SqlStatement[] = [
    buildRunInsert(runRow, guard.sql, guard.params),
    stmt(
      `UPDATE tickets SET status = 'consumed', consumed_reason = 'rejected', consumed_at = ?
       WHERE id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
         AND EXISTS (SELECT 1 FROM runs WHERE id = ? AND ticket_id = ? AND status = 'rejected')`,
      now,
      ticket.id,
      input.runId,
      ticket.id,
    ),
    stmt(
      `INSERT INTO settlement_outbox
         (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
       SELECT ?, ?, ?, ?, ?, 'semantic_rejected', ?, NULL
       WHERE EXISTS (SELECT 1 FROM runs WHERE id = ? AND ticket_id = ? AND status = 'rejected')
         AND EXISTS (SELECT 1 FROM tickets WHERE id = ? AND status = 'consumed' AND consumed_reason = 'rejected')
       ON CONFLICT(run_id) DO NOTHING`,
      input.runId,
      ticket.id,
      prepared.eventId,
      prepared.digest,
      prepared.encryptedSummary,
      now,
      input.runId,
      ticket.id,
      ticket.id,
    ),
  ];

  let batchError: unknown = null;
  try {
    await dbBatch(runtime.db, statements);
  } catch (err) {
    batchError = err;
  }
  // Re-read authoritative state after commit (or failure).
  const run = await dbFirst<{
    id: string;
    player_id: string;
    payload_sha256: string;
    status: string;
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
      refreshedTicket &&
      refreshedTicket.status === 'consumed' &&
      refreshedTicket.consumed_reason === 'rejected'
    ) {
      return respondForRejectedRun(runtime, run, input.rejectReason);
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (batchError) {
    // Explicit failure rolled back everything.
    const refreshedTicket = await dbFirst<TicketRow>(
      runtime.db,
      'SELECT * FROM tickets WHERE id = ?',
      ticket.id,
    );
    if (refreshedTicket && refreshedTicket.status !== 'open') {
      if (refreshedTicket.status === 'expired') {
        throw new ProblemError(410, 'ticket_expired');
      }
      throw new ProblemError(503, 'outcome_unknown');
    }
    throw new ProblemError(503, 'not_committed');
  }
  throw new ProblemError(503, 'outcome_unknown');
}

async function respondForRejectedRun(
  runtime: AppRuntime,
  run: { id: string; status: string; reject_reason: string | null },
  fallbackReason: string,
): Promise<Response> {
  const outbox = await dbFirst<{
    event_id: string;
    confirmed_at: number | null;
  }>(
    runtime.db,
    'SELECT event_id, confirmed_at FROM settlement_outbox WHERE run_id = ?',
    run.id,
  );
  if (!outbox) throw new ProblemError(503, 'outcome_unknown');
  if (outbox.confirmed_at === null) {
    const row = await dbFirst<OutboxRow>(
      runtime.db,
      'SELECT * FROM settlement_outbox WHERE event_id = ?',
      outbox.event_id,
    );
    const confirm = await confirmOutboxRow(runtime, row);
    if (confirm.status === 'pending') return pendingResponse(30);
    if (confirm.status === 'conflict' || confirm.status === 'missing') {
      throw new ProblemError(503, 'outcome_unknown');
    }
  }
  return problemSemantic(run.reject_reason ?? fallbackReason);
}

export function problemSemantic(rejectReason: string): Response {
  return new Response(
    JSON.stringify({
      type: 'https://ssbrunner.com/lb/problems/semantic_rejection',
      code: 'semantic_rejection',
      title: 'Semantic Rejection',
      status: 422,
      rejectReason,
    }),
    {
      status: 422,
      headers: { 'content-type': 'application/problem+json; charset=utf-8' },
    },
  );
}

import { confirmOutboxRow } from '../domain/outbox.ts';

export function problemMalformedExceeded(): Response {
  return new Response(
    JSON.stringify({
      type: 'https://ssbrunner.com/lb/problems/malformed_attempts_exceeded',
      code: 'malformed_attempts_exceeded',
      title: 'Malformed Attempts Exceeded',
      status: 422,
    }),
    {
      status: 422,
      headers: { 'content-type': 'application/problem+json; charset=utf-8' },
    },
  );
}

/**
 * Third malformed attempt: guarded INSERT submission_rejections + consume ticket +
 * settlement_outbox in one batch. No payload hash is fabricated.
 */
export async function rejectMalformedThirdAttempt(
  runtime: AppRuntime,
  ticket: TicketRow,
  player: PlayerRow,
): Promise<Response> {
  const now = runtime.now;
  const eventId = await deriveEventId('malformed_reject', ticket.run_id);
  const playerRef = await playerRefHmac(runtime.config, player.id);
  const summary = {
    eventType: 'malformed_rejected',
    httpStatus: 422,
    runId: ticket.run_id,
    ticketId: ticket.id,
    playerId: player.id,
    playerRef,
    quotaDay: ticket.quota_day,
    packHash: ticket.pack_hash,
    reason: 'malformed_attempts_exceeded',
    attempts: ticket.malformed_attempts,
    submitGraceSeconds: Math.floor(runtime.config.submitGraceMs / 1000),
    startGraceSeconds: Math.floor(runtime.config.startGraceMs / 1000),
    createdAt: now,
  };
  const prepared = await prepareOutbox(runtime, eventId, summary, now);
  const statements: SqlStatement[] = [
    stmt(
      `INSERT INTO submission_rejections (run_id, ticket_id, reason, attempts, created_at)
       SELECT run_id, id, 'malformed_attempts_exceeded', malformed_attempts, ?
       FROM tickets
       WHERE id = ? AND status = 'open' AND malformed_attempts >= ?
       ON CONFLICT DO NOTHING`,
      now,
      ticket.id,
      runtime.config.malformedAttemptLimit,
    ),
    stmt(
      `UPDATE tickets SET status = 'consumed', consumed_reason = 'rejected', consumed_at = ?
       WHERE id = ? AND status = 'open'
         AND EXISTS (SELECT 1 FROM submission_rejections WHERE ticket_id = ?)`,
      now,
      ticket.id,
      ticket.id,
    ),
    stmt(
      `INSERT INTO settlement_outbox
         (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
       SELECT run_id, id, ?, ?, ?, 'malformed_rejected', ?, NULL
       FROM tickets
       WHERE id = ? AND status = 'consumed' AND consumed_reason = 'rejected'
         AND EXISTS (SELECT 1 FROM submission_rejections WHERE ticket_id = ?)
       ON CONFLICT(run_id) DO NOTHING`,
      prepared.eventId,
      prepared.digest,
      prepared.encryptedSummary,
      now,
      ticket.id,
      ticket.id,
    ),
  ];
  let batchError: unknown = null;
  try {
    await dbBatch(runtime.db, statements);
  } catch (err) {
    batchError = err;
  }
  const rejection = await dbFirst<{ run_id: string; ticket_id: string }>(
    runtime.db,
    'SELECT * FROM submission_rejections WHERE run_id = ? OR ticket_id = ?',
    ticket.run_id,
    ticket.id,
  );
  const refreshed = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticket.id,
  );
  if (rejection) {
    if (!refreshed) throw new ProblemError(503, 'outcome_unknown');
    if (
      refreshed.status === 'consumed' &&
      refreshed.consumed_reason === 'rejected'
    ) {
      return respondForMalformedReceipt(runtime, ticket.id);
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (batchError) {
    if (refreshed && refreshed.status !== 'open') {
      if (refreshed.status === 'expired') {
        throw new ProblemError(410, 'ticket_expired');
      }
      throw new ProblemError(503, 'outcome_unknown');
    }
    throw new ProblemError(503, 'not_committed');
  }
  if (!refreshed) throw new ProblemError(503, 'outcome_unknown');
  if (refreshed.status === 'open') {
    // Someone else holds the open state; this request's guarded writes did nothing.
    throw new ProblemError(503, 'not_committed');
  }
  throw new ProblemError(503, 'outcome_unknown');
}

export async function respondForMalformedReceipt(
  runtime: AppRuntime,
  ticketId: string,
): Promise<Response> {
  const outbox = await dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
    ticketId,
  );
  if (!outbox) throw new ProblemError(503, 'outcome_unknown');
  if (outbox.confirmed_at !== null) return problemMalformedExceeded();
  const confirm = await confirmOutboxRow(runtime, outbox);
  if (confirm.status === 'confirmed') return problemMalformedExceeded();
  if (confirm.status === 'pending') return pendingResponse(30);
  throw new ProblemError(503, 'outcome_unknown');
}
