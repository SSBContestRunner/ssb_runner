// GET /runs/{runId}/result and GET /runs/{runId} (Protocol v1 §9.2, stage 8 §4.2).

import { dbFirst, dbRun } from '../db/client.ts';
import type {
  OutboxRow,
  RunRow,
  SubmissionRejectionRow,
  TicketRow,
} from '../domain/models.ts';
import { requireAuth } from '../http/auth.ts';
import {
  jsonResponse,
  ProblemError,
  pendingResponse,
} from '../http/problem.ts';
import { checkRateLimit } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { randomId } from '../protocol/crypto.ts';
import { readDetailObject } from './details.ts';

function logicalTicketState(
  ticket: TicketRow,
  now: number,
  startGraceMs: number,
): string {
  if (ticket.status !== 'open') return ticket.status;
  if (
    ticket.ledger_confirmed_at === null &&
    now > ticket.reservation_expires_at
  ) {
    return 'expired';
  }
  if (
    ticket.ledger_confirmed_at !== null &&
    ticket.started_at === null &&
    ticket.issued_at !== null &&
    now > ticket.issued_at + startGraceMs
  ) {
    return 'expired';
  }
  if (
    ticket.started_at !== null &&
    ticket.expires_at !== null &&
    now > ticket.expires_at
  ) {
    return 'expired';
  }
  return 'open';
}

export async function handleGetResult(
  runtime: AppRuntime,
  request: Request,
  pathRunId: string,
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
    'result',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE run_id = ? AND player_id = ?',
    pathRunId,
    player.id,
  );
  if (!ticket) throw new ProblemError(404, 'not_found');
  const run = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ?',
    pathRunId,
  );
  if (run) {
    if (run.player_id !== player.id) throw new ProblemError(404, 'not_found');
    const outbox = await dbFirst<OutboxRow>(
      runtime.db,
      'SELECT * FROM settlement_outbox WHERE run_id = ?',
      run.id,
    );
    if (!outbox || outbox.confirmed_at === null) {
      return jsonResponse(
        {
          runId: run.id,
          state: 'pending',
          retryAfter: 30,
        },
        200,
      );
    }
    return jsonResponse({
      runId: run.id,
      state: 'settled',
      initialStatus: run.initial_status,
      status: run.status,
      reviewReason: run.review_reason,
      verifiedScore: run.verified_score,
      verifiedQsoCount: run.verified_qso_count,
      normalizedScore: run.normalized_score,
      rejectReason: run.reject_reason,
    });
  }
  const rejection = await dbFirst<SubmissionRejectionRow>(
    runtime.db,
    'SELECT * FROM submission_rejections WHERE run_id = ? OR ticket_id = ?',
    pathRunId,
    ticket.id,
  );
  if (rejection) {
    const outbox = await dbFirst<OutboxRow>(
      runtime.db,
      'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
      ticket.id,
    );
    if (!outbox || outbox.confirmed_at === null) {
      return jsonResponse(
        { runId: pathRunId, state: 'pending', retryAfter: 30 },
        200,
      );
    }
    return jsonResponse({
      runId: pathRunId,
      state: 'settled',
      initialStatus: 'rejected',
      status: 'rejected',
      reviewReason: null,
      rejectReason: rejection.reason,
    });
  }
  const state = logicalTicketState(
    ticket,
    runtime.now,
    runtime.config.startGraceMs,
  );
  if (state === 'frozen') {
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (state === 'expired') {
    return jsonResponse({ runId: pathRunId, state: 'expired' });
  }
  if (state === 'voided') {
    return jsonResponse({ runId: pathRunId, state: 'voided' });
  }
  if (state === 'consumed') {
    if (ticket.consumed_reason === 'abandoned') {
      const outbox = await dbFirst<OutboxRow>(
        runtime.db,
        'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
        ticket.id,
      );
      if (!outbox || outbox.confirmed_at === null) {
        return jsonResponse(
          { runId: pathRunId, state: 'pending', retryAfter: 30 },
          200,
        );
      }
      return jsonResponse({ runId: pathRunId, state: 'abandoned' });
    }
    // Consumed without run/rejection record is an integrity condition.
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (ticket.ledger_confirmed_at === null) {
    return jsonResponse(
      { runId: pathRunId, state: 'open', retryAfter: 5 },
      200,
    );
  }
  return jsonResponse({ runId: pathRunId, state: 'open' });
}

export async function handleGetRunDetail(
  runtime: AppRuntime,
  request: Request,
  pathRunId: string,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  if (player.status === 'pending_deletion') {
    throw new ProblemError(403, 'account_pending_deletion');
  }
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  const run = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ? AND player_id = ?',
    pathRunId,
    player.id,
  );
  if (!run) throw new ProblemError(404, 'not_found');
  if (
    (run.status !== 'verified' && run.status !== 'quarantined') ||
    run.visibility !== 'public'
  ) {
    throw new ProblemError(404, 'not_found');
  }
  if (!run.detail_key) {
    throw new ProblemError(503, 'detail_unavailable');
  }
  if (run.detail_expires_at !== null && run.detail_expires_at < runtime.now) {
    throw new ProblemError(410, 'detail_expired');
  }
  const detail = await readDetailObject(runtime, run.detail_key);
  if (!detail.ok) {
    if (detail.missing) {
      try {
        await dbRun(
          runtime.db,
          `INSERT INTO integrity_incidents (id, kind, manifest_version, pack_hash, detail_json, created_at)
           VALUES (?, 'detail_missing', ?, ?, ?, ?)`,
          randomId('inc_'),
          run.manifest_version,
          run.pack_hash,
          JSON.stringify({ runId: run.id }),
          runtime.now,
        );
      } catch {
        // best effort
      }
      throw new ProblemError(503, 'detail_unavailable');
    }
    throw new ProblemError(503, 'not_committed');
  }
  const content = detail.content;
  if (!content) throw new ProblemError(503, 'detail_unavailable');
  return jsonResponse({
    runId: run.id,
    status: run.status,
    visibility: run.visibility,
    result: {
      initialStatus: run.initial_status,
      status: run.status,
      reviewReason: run.review_reason,
      verifiedScore: run.verified_score,
      verifiedQsoCount: run.verified_qso_count,
      normalizedScore: run.normalized_score,
      rejectReason: run.reject_reason,
    },
    finishedAtMs: content.finishedAtMs,
    served: content.served,
    answers: content.answers,
  });
}
