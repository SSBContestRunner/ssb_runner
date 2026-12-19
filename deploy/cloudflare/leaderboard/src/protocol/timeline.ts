// Timeline, wall clock and event validation (Protocol v1 §5).
// Pure function; no DB/R2/clock access. Input includes the single server `now`.

import {
  CLOCK_TOLERANCE_MS,
  DURATION_MS,
  FIRST_SERVED_MAX_MS,
  START_GRACE_MS,
} from './constants.ts';

export interface TimelineServed {
  ordinal: number;
  atMs: number;
}

export interface TimelineAnswer {
  ordinal: number;
  atMs: number;
}

export interface TimelineInput {
  issuedAt: number;
  startedAt: number | null;
  expiresAt: number;
  now: number;
  finishedAtMs: number;
  served: TimelineServed[];
  answers: TimelineAnswer[];
  minServeMs: number[];
  minAnswerMs: number[];
}

export type TimelineErrorCode =
  | 'not_started'
  | 'server_integrity'
  | 'expired'
  | 'timeline_invalid'
  | 'event_invalid';

export type TimelineResult =
  | { ok: true }
  | { ok: false; code: TimelineErrorCode };

const OK: TimelineResult = { ok: true };

function fail(code: TimelineErrorCode): TimelineResult {
  return { ok: false, code };
}

export interface TimelineOptions {
  startGraceMs?: number;
  clockToleranceMs?: number;
  durationMs?: number;
  firstServedMaxMs?: number;
}

export function validateTimeline(
  input: TimelineInput,
  options: TimelineOptions = {},
): TimelineResult {
  const startGraceMs = options.startGraceMs ?? START_GRACE_MS;
  const tolerance = options.clockToleranceMs ?? CLOCK_TOLERANCE_MS;
  const durationMs = options.durationMs ?? DURATION_MS;
  const firstServedMax = options.firstServedMaxMs ?? FIRST_SERVED_MAX_MS;

  // Step 3: started anchor.
  if (input.startedAt === null) return fail('not_started');
  const startedAt = input.startedAt;
  if (startedAt < input.issuedAt || startedAt > input.issuedAt + startGraceMs) {
    return fail('server_integrity');
  }

  // Step 4: wall clock upper bound (expired) then lower bound.
  if (input.now > input.expiresAt) return fail('expired');
  if (input.now < startedAt + durationMs - tolerance) {
    return fail('timeline_invalid');
  }

  // Step 5: logical finish.
  if (input.finishedAtMs !== durationMs) return fail('timeline_invalid');
  if (input.finishedAtMs > input.now - startedAt + tolerance) {
    return fail('timeline_invalid');
  }

  // Step 6: first served max.
  const firstServed = input.served[0];
  if (firstServed !== undefined && firstServed.atMs > firstServedMax) {
    return fail('timeline_invalid');
  }

  // Step 7: event range and upper bound.
  const upper = input.now - startedAt + tolerance;
  for (const event of input.served) {
    if (event.atMs < 0 || event.atMs >= input.finishedAtMs) {
      return fail('event_invalid');
    }
  }
  for (const event of input.answers) {
    if (event.atMs < 0 || event.atMs >= input.finishedAtMs) {
      return fail('event_invalid');
    }
  }
  for (const event of input.served) {
    if (event.atMs > upper) return fail('event_invalid');
  }
  for (const event of input.answers) {
    if (event.atMs > upper) return fail('event_invalid');
  }

  // Step 8: contiguous served ordinals 0..len-1 and min serve gaps.
  for (let i = 0; i < input.served.length; i += 1) {
    const event = input.served[i];
    if (!event || event.ordinal !== i) return fail('event_invalid');
  }
  for (let i = 1; i < input.served.length; i += 1) {
    const prev = input.served[i - 1];
    const curr = input.served[i];
    if (!prev || !curr) return fail('event_invalid');
    const minServe = input.minServeMs[i - 1] ?? 0;
    if (curr.atMs - prev.atMs < minServe) return fail('timeline_invalid');
  }

  // Step 9: answer ordinal range, uniqueness, min answer and next-served bounds.
  const seenAnswer = new Set<number>();
  for (const answer of input.answers) {
    if (
      answer.ordinal < 0 ||
      answer.ordinal >= input.served.length ||
      seenAnswer.has(answer.ordinal)
    ) {
      return fail('event_invalid');
    }
    seenAnswer.add(answer.ordinal);
  }
  const servedByOrdinal = new Map<number, TimelineServed>();
  for (const event of input.served) servedByOrdinal.set(event.ordinal, event);
  for (const answer of input.answers) {
    const servedEvent = servedByOrdinal.get(answer.ordinal);
    if (!servedEvent) return fail('event_invalid');
    const minAnswer = input.minAnswerMs[answer.ordinal] ?? 0;
    if (answer.atMs < servedEvent.atMs + minAnswer) {
      return fail('timeline_invalid');
    }
    const nextServed = servedByOrdinal.get(answer.ordinal + 1);
    const upperBound =
      nextServed !== undefined ? nextServed.atMs : input.finishedAtMs;
    if (answer.atMs >= upperBound) return fail('timeline_invalid');
  }

  return OK;
}

/**
 * Timeline subset that can be evaluated before the pack is fetched (no minServeMs /
 * minAnswerMs dependencies). Returns null when the basic checks pass.
 */
export function validateTimelineBasic(
  input: TimelineInput,
  options: TimelineOptions = {},
): TimelineResult {
  const startGraceMs = options.startGraceMs ?? START_GRACE_MS;
  const tolerance = options.clockToleranceMs ?? CLOCK_TOLERANCE_MS;
  const durationMs = options.durationMs ?? DURATION_MS;
  const firstServedMax = options.firstServedMaxMs ?? FIRST_SERVED_MAX_MS;

  if (input.startedAt === null) return fail('not_started');
  const startedAt = input.startedAt;
  if (startedAt < input.issuedAt || startedAt > input.issuedAt + startGraceMs) {
    return fail('server_integrity');
  }
  if (input.now > input.expiresAt) return fail('expired');
  if (input.now < startedAt + durationMs - tolerance) {
    return fail('timeline_invalid');
  }
  if (input.finishedAtMs !== durationMs) return fail('timeline_invalid');
  if (input.finishedAtMs > input.now - startedAt + tolerance) {
    return fail('timeline_invalid');
  }
  const firstServed = input.served[0];
  if (firstServed !== undefined && firstServed.atMs > firstServedMax) {
    return fail('timeline_invalid');
  }
  const upper = input.now - startedAt + tolerance;
  for (const event of input.served) {
    if (event.atMs < 0 || event.atMs >= input.finishedAtMs) {
      return fail('event_invalid');
    }
  }
  for (const event of input.answers) {
    if (event.atMs < 0 || event.atMs >= input.finishedAtMs) {
      return fail('event_invalid');
    }
  }
  for (const event of input.served) {
    if (event.atMs > upper) return fail('event_invalid');
  }
  for (const event of input.answers) {
    if (event.atMs > upper) return fail('event_invalid');
  }
  for (let i = 0; i < input.served.length; i += 1) {
    const event = input.served[i];
    if (!event || event.ordinal !== i) return fail('event_invalid');
  }
  const seenAnswer = new Set<number>();
  for (const answer of input.answers) {
    if (
      answer.ordinal < 0 ||
      answer.ordinal >= input.served.length ||
      seenAnswer.has(answer.ordinal)
    ) {
      return fail('event_invalid');
    }
    seenAnswer.add(answer.ordinal);
  }
  return OK;
}

/** Pack-dependent checks run after the trusted pack is fetched (step 7). */
export function validateTimelinePackEvents(
  input: TimelineInput,
): TimelineResult {
  for (let i = 1; i < input.served.length; i += 1) {
    const prev = input.served[i - 1];
    const curr = input.served[i];
    if (!prev || !curr) return fail('event_invalid');
    const minServe = input.minServeMs[i - 1] ?? 0;
    if (curr.atMs - prev.atMs < minServe) return fail('timeline_invalid');
  }
  const servedByOrdinal = new Map<number, TimelineServed>();
  for (const event of input.served) servedByOrdinal.set(event.ordinal, event);
  for (const answer of input.answers) {
    const servedEvent = servedByOrdinal.get(answer.ordinal);
    if (!servedEvent) return fail('event_invalid');
    const minAnswer = input.minAnswerMs[answer.ordinal] ?? 0;
    if (answer.atMs < servedEvent.atMs + minAnswer) {
      return fail('timeline_invalid');
    }
    const nextServed = servedByOrdinal.get(answer.ordinal + 1);
    const upperBound =
      nextServed !== undefined ? nextServed.atMs : input.finishedAtMs;
    if (answer.atMs >= upperBound) return fail('timeline_invalid');
  }
  return OK;
}
