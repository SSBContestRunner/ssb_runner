// POST /runs/{runId}/result pipeline (Protocol v1 §6.4): auth -> ownership -> rejection
// receipt -> structure/size -> canonical hash + idempotency -> ticket state -> timeline
// -> trust/pack -> event semantics -> settlement.

import { changesOf, dbFirst, dbRun, stmt } from '../db/client.ts';
import { loadEffectiveFlags } from '../domain/flags.ts';
import type {
  OutboxRow,
  PlayerRow,
  RunRow,
  SubmissionRejectionRow,
  TicketRow,
} from '../domain/models.ts';
import { confirmOutboxRow, getOutboxByTicketId } from '../domain/outbox.ts';
import {
  assertPlayerNotPending,
  reloadPlayer,
  requireAuth,
} from '../http/auth.ts';
import { checkBodyHeaders, readJsonObject } from '../http/body.ts';
import {
  jsonResponse,
  ProblemError,
  pendingResponse,
  problem,
  problemFromError,
} from '../http/problem.ts';
import { checkRateLimit } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { loadPackForTicket } from '../packs/packs.ts';
import { computeBoardKey } from '../protocol/board.ts';
import { DOMAIN_SUBMIT, RUN_ID_RE } from '../protocol/constants.ts';
import { randomId, sha256Hex } from '../protocol/crypto.ts';
import { domainBytes } from '../protocol/lbc1.ts';
import { checkScoreBounds, scoreSubmission } from '../protocol/scoring.ts';
import {
  type TimelineInput,
  validateTimelineBasic,
  validateTimelinePackEvents,
} from '../protocol/timeline.ts';
import {
  problemSemantic,
  rejectMalformedThirdAttempt,
  rejectSemantic,
  respondForMalformedReceipt,
} from '../settlement/reject.ts';
import { evaluateRisk } from '../settlement/risk.ts';
import { resultBody, settleAcceptedRun } from '../settlement/settle.ts';
import { lazyExpirePlayerTickets } from '../tickets/quota.ts';
import { loadTrustedManifest } from '../trust/manifest.ts';
import { parseStrictJson, StrictJsonError } from '../util/strictJson.ts';
import { parseSubmissionPayload, type SubmissionPayload } from './parse.ts';

async function payloadHashOf(payload: SubmissionPayload): Promise<string> {
  const map = {
    schemaVersion: payload.schemaVersion,
    ticketId: payload.ticketId,
    runId: payload.runId,
    packHash: payload.packHash,
    finishedAtMs: payload.finishedAtMs,
    served: payload.served.map((s) => ({ ordinal: s.ordinal, atMs: s.atMs })),
    answers: payload.answers.map((a) => ({
      ordinal: a.ordinal,
      atMs: a.atMs,
      callsign: a.callsign,
      exchange: a.exchange,
    })),
  };
  return sha256Hex(domainBytes(DOMAIN_SUBMIT, map));
}

async function recordIntegrityIncident(
  runtime: AppRuntime,
  kind: string,
  ticket: TicketRow,
  detail: Record<string, unknown>,
): Promise<void> {
  try {
    await dbRun(
      runtime.db,
      `INSERT INTO integrity_incidents (id, kind, manifest_version, pack_hash, detail_json, created_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
      randomId('inc_'),
      kind,
      ticket.manifest_version,
      ticket.pack_hash,
      JSON.stringify(detail),
      runtime.now,
    );
  } catch {
    // Alert bookkeeping must not alter the error classification.
  }
  try {
    runtime.deps.onIntegrityIncident?.(kind);
  } catch {
    // ignore test hook errors
  }
}

async function replayExistingRun(
  runtime: AppRuntime,
  run: RunRow,
): Promise<Response> {
  const outbox = await dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE run_id = ?',
    run.id,
  );
  if (!outbox) throw new ProblemError(503, 'outcome_unknown');
  if (outbox.confirmed_at === null) {
    const confirm = await confirmOutboxRow(runtime, outbox);
    if (confirm.status === 'pending') return pendingResponse(30);
    if (confirm.status !== 'confirmed') {
      throw new ProblemError(503, 'outcome_unknown');
    }
  }
  if (run.initial_status === 'rejected') {
    return problemSemantic(run.reject_reason ?? 'timeline_invalid');
  }
  return jsonResponse(resultBody(run, true), 200);
}

async function respondForRejectionRow(
  runtime: AppRuntime,
  ticket: TicketRow,
): Promise<Response> {
  return respondForMalformedReceipt(runtime, ticket.id);
}

async function handleMalformedFailure(
  runtime: AppRuntime,
  ticket: TicketRow,
  player: PlayerRow,
  status: number,
  code: string,
): Promise<Response> {
  const config = runtime.config;
  const now = runtime.now;
  const fresh = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticket.id,
  );
  if (!fresh) throw new ProblemError(503, 'outcome_unknown');
  if (fresh.status !== 'open') {
    if (fresh.status === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    if (fresh.status === 'voided') {
      throw new ProblemError(410, 'ticket_voided');
    }
    if (fresh.status === 'frozen') {
      throw new ProblemError(503, 'outcome_unknown');
    }
    if (fresh.status === 'consumed' && fresh.consumed_reason === 'rejected') {
      const rejection = await dbFirst<SubmissionRejectionRow>(
        runtime.db,
        'SELECT * FROM submission_rejections WHERE ticket_id = ?',
        fresh.id,
      );
      if (rejection) return respondForRejectionRow(runtime, fresh);
      throw new ProblemError(503, 'outcome_unknown');
    }
    if (fresh.status === 'consumed' && fresh.consumed_reason === 'abandoned') {
      throw new ProblemError(409, 'abandoned');
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (fresh.ledger_confirmed_at === null) {
    throw new ProblemError(409, 'ticket_not_ready');
  }
  const now2 = now;
  let res: import('../types.ts').D1Result;
  try {
    res = await dbRun(
      runtime.db,
      `UPDATE tickets SET malformed_attempts = malformed_attempts + 1
       WHERE id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
         AND (
           (started_at IS NULL AND issued_at IS NOT NULL AND issued_at + ? >= ?)
           OR (started_at IS NOT NULL AND expires_at IS NOT NULL AND expires_at >= ?)
         )`,
      fresh.id,
      config.startGraceMs,
      now2,
      now2,
    );
  } catch {
    throw new ProblemError(503, 'not_committed');
  }
  if (changesOf(res) !== 1) {
    await lazyExpirePlayerTickets(runtime.db, player.id, now, config);
    const recheck = await dbFirst<TicketRow>(
      runtime.db,
      'SELECT * FROM tickets WHERE id = ?',
      fresh.id,
    );
    if (!recheck) throw new ProblemError(503, 'outcome_unknown');
    if (recheck.status === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    if (
      recheck.status === 'consumed' &&
      recheck.consumed_reason === 'rejected'
    ) {
      return respondForRejectionRow(runtime, recheck);
    }
    if (
      recheck.status === 'consumed' &&
      recheck.consumed_reason === 'abandoned'
    ) {
      throw new ProblemError(409, 'abandoned');
    }
    if (recheck.status === 'frozen') {
      throw new ProblemError(503, 'outcome_unknown');
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  const updated = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    fresh.id,
  );
  if (!updated) throw new ProblemError(503, 'outcome_unknown');
  if (updated.status !== 'open') {
    if (
      updated.status === 'consumed' &&
      updated.consumed_reason === 'rejected'
    ) {
      const rejection = await dbFirst<SubmissionRejectionRow>(
        runtime.db,
        'SELECT * FROM submission_rejections WHERE ticket_id = ?',
        updated.id,
      );
      if (rejection) return respondForRejectionRow(runtime, updated);
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (updated.malformed_attempts >= config.malformedAttemptLimit) {
    return rejectMalformedThirdAttempt(runtime, updated, player);
  }
  return problem(status, code);
}

async function handleSemanticReject(
  runtime: AppRuntime,
  ticket: TicketRow,
  player: PlayerRow,
  payload: SubmissionPayload,
  payloadSha256: string,
  rejectReason: string,
): Promise<Response> {
  const startedAt = ticket.started_at;
  const endedAt =
    startedAt !== null ? startedAt + ticket.duration_seconds * 1000 : null;
  return rejectSemantic(runtime, {
    ticket,
    player,
    payloadSha256,
    finishedAtMs: payload.finishedAtMs,
    rejectReason,
    startedAt,
    endedAt,
    runId: ticket.run_id,
  });
}

async function readSubmissionBody(
  runtime: AppRuntime,
  request: Request,
): Promise<
  { ok: true; body: unknown } | { ok: false; status: number; code: string }
> {
  const config = runtime.config;
  const headerCheck = checkBodyHeaders(request, config.payloadMaxBytes);
  if (!headerCheck.ok) {
    return { ok: false, status: headerCheck.status, code: headerCheck.code };
  }
  if (headerCheck.contentLength === 0) {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  const contentType = request.headers.get('content-type');
  const mediaType = contentType?.split(';')[0]?.trim().toLowerCase() ?? '';
  if (mediaType !== 'application/json') {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  let buffer: ArrayBuffer;
  try {
    buffer = await request.arrayBuffer();
  } catch {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  if (buffer.byteLength > config.payloadMaxBytes) {
    return { ok: false, status: 413, code: 'payload_too_large' };
  }
  if (buffer.byteLength !== headerCheck.contentLength) {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  let text: string;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(buffer);
  } catch {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  try {
    return { ok: true, body: parseStrictJson(text) };
  } catch (err) {
    if (err instanceof StrictJsonError) {
      return { ok: false, status: 400, code: 'malformed_payload' };
    }
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
}

export async function handleSubmitResult(
  runtime: AppRuntime,
  request: Request,
  pathRunId: string,
): Promise<Response> {
  try {
    return await submitPipeline(runtime, request, pathRunId);
  } catch (err) {
    if (err instanceof ProblemError) {
      return problemFromError(err);
    }
    // Unexpected D1/dependency failure in the pipeline: fail closed without consuming.
    return problem(503, 'not_committed');
  }
}

async function submitPipeline(
  runtime: AppRuntime,
  request: Request,
  pathRunId: string,
): Promise<Response> {
  const config = runtime.config;
  const now = runtime.now;

  // Step 0: authentication (no body read, no ticket lookup, no counting).
  const auth = await requireAuth(runtime, request);
  const player = auth.player;
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  if (!RUN_ID_RE.test(pathRunId)) {
    throw new ProblemError(404, 'not_found');
  }

  // Step 1: path ownership lookup (no body read).
  let ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE run_id = ? AND player_id = ?',
    pathRunId,
    player.id,
  );
  if (!ticket) throw new ProblemError(404, 'not_found');

  await checkRateLimit(
    runtime.db,
    config,
    'submit',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: player.id },
    ],
    runtime.now,
  );

  // Lazy expiration on authenticated ticket paths.
  await lazyExpirePlayerTickets(runtime.db, player.id, now, config);
  ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticket.id,
  );
  if (!ticket) throw new ProblemError(404, 'not_found');

  // Step 1a: no-payload terminal receipt.
  const rejection = await dbFirst<SubmissionRejectionRow>(
    runtime.db,
    'SELECT * FROM submission_rejections WHERE run_id = ? OR ticket_id = ?',
    ticket.run_id,
    ticket.id,
  );
  if (rejection) {
    return respondForRejectionRow(runtime, ticket);
  }

  // Terminal ticket states are rejected before reading the body (matrix bodyRead=false).
  if (ticket.status === 'frozen') {
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (ticket.status === 'expired') {
    throw new ProblemError(410, 'ticket_expired');
  }
  if (ticket.status === 'voided') {
    throw new ProblemError(410, 'ticket_voided');
  }
  if (ticket.status === 'consumed' && ticket.consumed_reason === 'abandoned') {
    throw new ProblemError(409, 'abandoned');
  }

  // Explicit admin incident / readonly freeze stops in-flight submit acceptance.
  const flags = await loadEffectiveFlags(runtime.db, config);
  if (flags.readonly || flags.incidentStopSubmit) {
    throw new ProblemError(503, 'not_committed');
  }
  if (!flags.submit) {
    throw new ProblemError(503, 'service_frozen');
  }

  if (ticket.status === 'open' && ticket.ledger_confirmed_at === null) {
    throw new ProblemError(409, 'ticket_not_ready');
  }

  // Step 2: body headers/size/structure.
  const rawBody = await readSubmissionBody(runtime, request);
  if (!rawBody.ok) {
    return handleMalformedFailure(
      runtime,
      ticket,
      player,
      rawBody.status,
      rawBody.code,
    );
  }
  const parsed = parseSubmissionPayload(
    rawBody.body,
    ticket,
    pathRunId,
    config.rawFieldMaxChars,
  );
  if (!parsed.ok) {
    if (parsed.code === 'run_mismatch') {
      return problem(409, 'run_mismatch');
    }
    return handleMalformedFailure(
      runtime,
      ticket,
      player,
      400,
      'malformed_payload',
    );
  }
  const payload = parsed.payload;

  // Step 3: canonical payload hash + idempotency BEFORE ticket state.
  const payloadSha256 = await payloadHashOf(payload);
  const existingRun = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ?',
    pathRunId,
  );
  if (existingRun) {
    if (existingRun.player_id !== player.id) {
      throw new ProblemError(404, 'not_found');
    }
    if (existingRun.payload_sha256 === payloadSha256) {
      return replayExistingRun(runtime, existingRun);
    }
    throw new ProblemError(409, 'run_payload_conflict');
  }

  // Step 4: ticket state (open + confirmed + identity/consent/binding integrity).
  if (ticket.status !== 'open') {
    if (
      ticket.status === 'consumed' &&
      ticket.consumed_reason === 'abandoned'
    ) {
      throw new ProblemError(409, 'abandoned');
    }
    throw new ProblemError(503, 'outcome_unknown');
  }
  if (ticket.ledger_confirmed_at === null) {
    throw new ProblemError(409, 'ticket_not_ready');
  }
  if (
    !ticket.consent_version ||
    ticket.consent_version !== config.consentVersion ||
    ticket.issued_at === null ||
    ticket.expires_at === null
  ) {
    throw new ProblemError(503, 'not_committed');
  }
  const freshPlayer = await reloadPlayer(runtime, player.id);
  if (!freshPlayer) throw new ProblemError(401, 'unauthorized');
  assertPlayerNotPending(freshPlayer);
  if (freshPlayer.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  if (
    freshPlayer.binding_version !== ticket.binding_version ||
    freshPlayer.station_callsign !== ticket.station_callsign ||
    freshPlayer.consent_version !== config.consentVersion
  ) {
    throw new ProblemError(503, 'not_committed');
  }

  // Step 5: start anchor, wall clock and packet hash.
  const startedAt = ticket.started_at;
  if (startedAt === null) {
    return handleSemanticReject(
      runtime,
      ticket,
      freshPlayer,
      payload,
      payloadSha256,
      'not_started',
    );
  }
  if (
    startedAt < ticket.issued_at ||
    startedAt > ticket.issued_at + config.startGraceMs
  ) {
    throw new ProblemError(503, 'not_committed');
  }
  if (payload.packHash !== ticket.pack_hash) {
    return handleSemanticReject(
      runtime,
      ticket,
      freshPlayer,
      payload,
      payloadSha256,
      'pack_hash_mismatch',
    );
  }

  const basicInput: TimelineInput = {
    issuedAt: ticket.issued_at,
    startedAt,
    expiresAt: ticket.expires_at,
    now,
    finishedAtMs: payload.finishedAtMs,
    served: payload.served,
    answers: payload.answers,
    minServeMs: [],
    minAnswerMs: [],
  };
  const basic = validateTimelineBasic(basicInput, {
    startGraceMs: config.startGraceMs,
    clockToleranceMs: config.clockToleranceMs,
    durationMs: ticket.duration_seconds * 1000,
    firstServedMaxMs: config.startGraceMs + config.clockToleranceMs,
  });
  if (!basic.ok) {
    if (basic.code === 'expired') {
      await lazyExpirePlayerTickets(runtime.db, player.id, now, config);
      throw new ProblemError(410, 'ticket_expired');
    }
    if (basic.code === 'server_integrity') {
      throw new ProblemError(503, 'not_committed');
    }
    if (basic.code === 'not_started') {
      return handleSemanticReject(
        runtime,
        ticket,
        freshPlayer,
        payload,
        payloadSha256,
        'not_started',
      );
    }
    return handleSemanticReject(
      runtime,
      ticket,
      freshPlayer,
      payload,
      payloadSha256,
      basic.code,
    );
  }

  // Step 6: per-request trust policy + manifest signature + R2 pack + cross assertions.
  const manifestResult = await loadTrustedManifest(
    runtime.trustRuntime,
    config,
    {
      manifestVersion: ticket.manifest_version,
      purpose: 'existing',
      packHash: ticket.pack_hash,
      now,
      ticketExpiresAt: ticket.expires_at,
    },
  );
  if (!manifestResult.ok) {
    if (manifestResult.code === 'pack_integrity_failed') {
      await recordIntegrityIncident(
        runtime,
        'manifest_entry_mismatch',
        ticket,
        {
          reason: manifestResult.reason,
        },
      );
      throw new ProblemError(503, 'pack_integrity_failed');
    }
    throw new ProblemError(503, manifestResult.code);
  }
  const packResult = await loadPackForTicket(
    runtime.trustRuntime,
    manifestResult.entry,
    {
      packHash: ticket.pack_hash,
      packObjectKey: ticket.pack_object_key,
      packLength: ticket.pack_length,
      maxScore: ticket.max_score,
      stationContinent: ticket.station_continent,
      variantNonce: ticket.variant_nonce,
      contestId: ticket.contest_id,
      modeId: ticket.mode_id,
      difficultyId: ticket.difficulty_id,
      durationSeconds: ticket.duration_seconds,
      rulesetVersion: ticket.ruleset_version,
      contentVersion: ticket.content_version,
      generatorVersion: ticket.generator_version,
      seedPoolVersion: ticket.seed_pool_version,
    },
  );
  if (!packResult.ok) {
    if (packResult.code === 'pack_integrity_failed') {
      await recordIntegrityIncident(runtime, 'pack_integrity_failed', ticket, {
        reason: packResult.reason,
      });
      throw new ProblemError(503, 'pack_integrity_failed');
    }
    throw new ProblemError(503, packResult.code);
  }
  const pack = packResult.pack;

  // Step 7: pack-dependent event semantics (min serve / min answer / next served).
  const packTimelineInput: TimelineInput = {
    ...basicInput,
    minServeMs: pack.items.map((item) => item.minServeMs),
    minAnswerMs: pack.items.map((item) => item.minAnswerMs),
  };
  const packEvents = validateTimelinePackEvents(packTimelineInput);
  if (!packEvents.ok) {
    if (packEvents.code === 'server_integrity') {
      throw new ProblemError(503, 'not_committed');
    }
    if (packEvents.code === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    if (packEvents.code === 'not_started') {
      return handleSemanticReject(
        runtime,
        ticket,
        freshPlayer,
        payload,
        payloadSha256,
        'not_started',
      );
    }
    return handleSemanticReject(
      runtime,
      ticket,
      freshPlayer,
      payload,
      payloadSha256,
      packEvents.code,
    );
  }

  // Step 8: dedupe/scoring, bound check and risk before any write.
  const score = scoreSubmission(
    pack,
    ticket.station_continent,
    payload.served,
    payload.answers,
  );
  const bounds = checkScoreBounds(pack, ticket.station_continent, score);
  if (!bounds.ok) {
    await recordIntegrityIncident(runtime, 'score_bound_violation', ticket, {
      reason: bounds.reason ?? 'bound_violation',
    });
    throw new ProblemError(503, 'not_committed');
  }
  const risk = await evaluateRisk(
    runtime.db,
    config,
    freshPlayer,
    ticket,
    payload.served,
    payload.answers,
    score,
    startedAt,
    now,
  );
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
  return settleAcceptedRun(runtime, {
    ticket,
    player: freshPlayer,
    runId: pathRunId,
    payloadSha256,
    finishedAtMs: payload.finishedAtMs,
    served: payload.served,
    answers: payload.answers,
    score,
    risk,
    pack,
    startedAt,
    boardKey,
  });
}
