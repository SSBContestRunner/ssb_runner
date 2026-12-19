// Structural validation of the submission payload (Protocol v1 §2.2, §6.4).

import type { TicketRow } from '../domain/models.ts';
import { normalizeCallsign, normalizeExchange } from '../protocol/callsign.ts';
import { HEX64_RE, RUN_ID_RE, TICKET_ID_RE } from '../protocol/constants.ts';
import type { AnswerEvent, ServedEvent } from '../protocol/scoring.ts';
import { scalarLength } from '../util/strictJson.ts';

export interface SubmissionPayload {
  schemaVersion: 1;
  ticketId: string;
  runId: string;
  packHash: string;
  finishedAtMs: number;
  served: ServedEvent[];
  answers: AnswerEvent[];
}

export type ParseOutcome =
  | { ok: true; payload: SubmissionPayload }
  | {
      ok: false;
      status: 400 | 409;
      code: 'malformed_payload' | 'run_mismatch';
      malformed: boolean;
    };

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return (
    value !== null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.getPrototypeOf(value) === Object.prototype
  );
}

function hasExactKeys(
  record: Record<string, unknown>,
  keys: string[],
): boolean {
  if (Object.keys(record).length !== keys.length) return false;
  for (const key of keys) {
    if (!(key in record)) return false;
  }
  return true;
}

function isInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value);
}

function malformed(): ParseOutcome {
  return { ok: false, status: 400, code: 'malformed_payload', malformed: true };
}

export function parseSubmissionPayload(
  body: unknown,
  ticket: TicketRow,
  pathRunId: string,
  rawFieldMaxChars: number,
): ParseOutcome {
  if (!isPlainObject(body)) return malformed();
  if (
    !hasExactKeys(body, [
      'schemaVersion',
      'ticketId',
      'runId',
      'packHash',
      'finishedAtMs',
      'served',
      'answers',
    ])
  ) {
    return malformed();
  }
  if (body.schemaVersion !== 1) return malformed();
  if (typeof body.ticketId !== 'string' || !TICKET_ID_RE.test(body.ticketId)) {
    return malformed();
  }
  if (typeof body.runId !== 'string' || !RUN_ID_RE.test(body.runId)) {
    return malformed();
  }
  if (typeof body.packHash !== 'string' || !HEX64_RE.test(body.packHash)) {
    return malformed();
  }
  if (!isInt(body.finishedAtMs)) return malformed();
  if (!Array.isArray(body.served) || !Array.isArray(body.answers)) {
    return malformed();
  }
  if (body.served.length < 1 || body.served.length > ticket.pack_length) {
    return malformed();
  }
  if (body.answers.length > body.served.length) return malformed();

  const served: ServedEvent[] = [];
  let prevOrdinal: number | null = null;
  for (const raw of body.served) {
    if (!isPlainObject(raw)) return malformed();
    if (!hasExactKeys(raw, ['ordinal', 'atMs'])) return malformed();
    if (!isInt(raw.ordinal) || !isInt(raw.atMs)) return malformed();
    if (prevOrdinal !== null && raw.ordinal <= prevOrdinal) return malformed();
    prevOrdinal = raw.ordinal;
    served.push({ ordinal: raw.ordinal, atMs: raw.atMs });
  }
  const answers: AnswerEvent[] = [];
  prevOrdinal = null;
  for (const raw of body.answers) {
    if (!isPlainObject(raw)) return malformed();
    if (!hasExactKeys(raw, ['ordinal', 'atMs', 'callsign', 'exchange'])) {
      return malformed();
    }
    if (
      !isInt(raw.ordinal) ||
      !isInt(raw.atMs) ||
      typeof raw.callsign !== 'string' ||
      typeof raw.exchange !== 'string'
    ) {
      return malformed();
    }
    if (prevOrdinal !== null && raw.ordinal <= prevOrdinal) return malformed();
    prevOrdinal = raw.ordinal;
    if (scalarLength(raw.callsign) > rawFieldMaxChars) return malformed();
    if (scalarLength(raw.exchange) > rawFieldMaxChars) return malformed();
    const callsign = normalizeCallsign(raw.callsign);
    if (!callsign.ok) return malformed();
    const exchange = normalizeExchange(raw.exchange, ticket.contest_id);
    if (!exchange.ok) return malformed();
    answers.push({
      ordinal: raw.ordinal,
      atMs: raw.atMs,
      callsign: raw.callsign,
      exchange: raw.exchange,
    });
  }
  if (body.ticketId !== ticket.id) return malformed();
  if (body.runId !== pathRunId || ticket.run_id !== pathRunId) {
    return { ok: false, status: 409, code: 'run_mismatch', malformed: false };
  }
  return {
    ok: true,
    payload: {
      schemaVersion: 1,
      ticketId: body.ticketId,
      runId: body.runId,
      packHash: body.packHash,
      finishedAtMs: body.finishedAtMs,
      served,
      answers,
    },
  };
}
