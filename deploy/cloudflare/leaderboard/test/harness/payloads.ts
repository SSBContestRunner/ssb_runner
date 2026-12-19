// Submission payload builders, standard flow helpers and direct run-row seeding for
// leaderboard/lifecycle tests.

import { dbBatch, dbRun } from '../../src/db/client.ts';
import { recomputeForEndedAt } from '../../src/leaderboard/recompute.ts';
import {
  computeBoardKey,
  windowKeysForEndedAt,
} from '../../src/protocol/board.ts';
import {
  CONTENT_VERSION,
  CONTEST_ID,
  DIFFICULTY_ID,
  DURATION_SECONDS,
  GENERATOR_VERSION,
  MODE_ID,
  RULESET_VERSION,
  SEED_POOL_VERSION,
} from '../../src/protocol/constants.ts';
import { randomHex } from '../../src/protocol/crypto.ts';
import type { Pack } from '../../src/protocol/pack.ts';
import type { AnswerEvent, ServedEvent } from '../../src/protocol/scoring.ts';
import type { TestAuth, TestHarness } from './harness.ts';

export const CANONICAL_BOARD_INPUTS = {
  contestId: CONTEST_ID,
  modeId: MODE_ID,
  difficultyId: DIFFICULTY_ID,
  durationBucket: `${DURATION_SECONDS}s`,
  rulesetVersion: RULESET_VERSION,
  contentVersion: CONTENT_VERSION,
  generatorVersion: GENERATOR_VERSION,
  seedPoolVersion: SEED_POOL_VERSION,
};

export async function canonicalBoardKey(): Promise<string> {
  return computeBoardKey(CANONICAL_BOARD_INPUTS);
}

export interface SubmissionPayloadMap {
  schemaVersion: 1;
  ticketId: string;
  runId: string;
  packHash: string;
  finishedAtMs: number;
  served: ServedEvent[];
  answers: AnswerEvent[];
}

export interface BuildPayloadOptions {
  includeAnswers?: boolean;
  answerOrdinals?: number[];
  rawCallsignTransform?: (callsign: string, ordinal: number) => string;
  rawExchangeTransform?: (exchange: string, ordinal: number) => string;
  finishedAtMs?: number;
  servedOffsetMs?: number;
}

export function buildPayload(
  ticket: { ticketId: string; runId: string; packHash: string },
  pack: Pack,
  options: BuildPayloadOptions = {},
): SubmissionPayloadMap {
  const includeAnswers = options.includeAnswers !== false;
  const allowedAnswers = options.answerOrdinals
    ? new Set(options.answerOrdinals)
    : null;
  const finishedAtMs = options.finishedAtMs ?? 1_800_000;
  const served: ServedEvent[] = [];
  const answers: AnswerEvent[] = [];
  let cursor = 1200 + (options.servedOffsetMs ?? 0);
  let previousAnswerAt: number | null = null;
  for (let i = 0; i < pack.items.length; i += 1) {
    const item = pack.items[i];
    if (!item) continue;
    if (i > 0) {
      const prev = pack.items[i - 1];
      const minGap = prev ? prev.minServeMs : 0;
      const base = served[served.length - 1]?.atMs ?? 0;
      const candidate = base + minGap;
      cursor =
        previousAnswerAt !== null
          ? Math.max(candidate, previousAnswerAt + 1)
          : candidate;
    }
    served.push({ ordinal: i, atMs: cursor });
    if (includeAnswers && (!allowedAnswers || allowedAnswers.has(i))) {
      const answerAt = cursor + item.minAnswerMs;
      if (answerAt < finishedAtMs) {
        const rawCallsign = options.rawCallsignTransform
          ? options.rawCallsignTransform(item.callsign, i)
          : item.callsign.toLowerCase();
        const rawExchange = options.rawExchangeTransform
          ? options.rawExchangeTransform(item.exchange, i)
          : `00${item.exchange}`;
        answers.push({
          ordinal: i,
          atMs: answerAt,
          callsign: rawCallsign,
          exchange: rawExchange,
        });
        previousAnswerAt = answerAt;
      }
    }
  }
  return {
    schemaVersion: 1,
    ticketId: ticket.ticketId,
    runId: ticket.runId,
    packHash: ticket.packHash,
    finishedAtMs,
    served,
    answers,
  };
}

export interface StandardFlowResult {
  auth: TestAuth;
  callsign: string;
  playerId: string;
  publicId: string;
  recoveryCode: string;
  ticket: any;
  pack: Pack;
  payload: SubmissionPayloadMap;
  startedAt: number;
  submitAt: number;
  issueStatus: number;
  startStatus: number;
}

export async function setupPlayerWithTicket(
  h: TestHarness,
  callsign: string,
  options: {
    seedPool?: boolean;
    poolCount?: number;
    continent?: 'AS' | 'NA' | 'EU' | 'OC' | 'SA' | 'AF';
    issue?: boolean;
    start?: boolean;
    buildPayloadOptions?: BuildPayloadOptions;
  } = {},
): Promise<StandardFlowResult> {
  if (options.seedPool !== false) {
    await h.ensureAvailablePacks(
      options.continent ?? 'AS',
      options.poolCount ?? 1,
    );
  }
  const reg = await h.register(callsign);
  if (reg.status !== 201) {
    throw new Error(
      `register failed: ${reg.status} ${JSON.stringify(reg.body)}`,
    );
  }
  const consentRes = await h.json(
    'POST',
    '/api/lb/v1/me/consent',
    { consentVersion: '2026-12-15' },
    { auth: reg.auth },
  );
  if (consentRes.status !== 200) {
    throw new Error(
      `consent failed: ${consentRes.status} ${JSON.stringify(consentRes.body)}`,
    );
  }
  const issued = await h.issueTicket(reg.auth);
  if (issued.status !== 201) {
    return {
      auth: reg.auth,
      callsign,
      playerId: reg.body.playerId,
      publicId: reg.body.publicId,
      recoveryCode: reg.body.recoveryCode,
      ticket: null,
      pack: null as unknown as Pack,
      payload: null as unknown as SubmissionPayloadMap,
      startedAt: 0,
      submitAt: 0,
      issueStatus: issued.status,
      startStatus: 0,
    };
  }
  const ticket = issued.body;
  const pack = h.packsByHash.get(ticket.packHash);
  if (!pack) throw new Error(`pack not found for ${ticket.packHash}`);
  const payload = buildPayload(ticket, pack, options.buildPayloadOptions ?? {});
  let startedAt = ticket.issuedAt + 1000;
  let startStatus = 0;
  if (options.start !== false) {
    const started = await h.startTicket(reg.auth, ticket);
    startStatus = started.status;
    startedAt = started.body?.startedAt ?? startedAt;
  }
  return {
    auth: reg.auth,
    callsign,
    playerId: reg.body.playerId,
    publicId: reg.body.publicId,
    recoveryCode: reg.body.recoveryCode,
    ticket,
    pack,
    payload,
    startedAt,
    submitAt: startedAt + 1_800_100,
    issueStatus: issued.status,
    startStatus,
  };
}

export async function submitPayload(
  h: TestHarness,
  auth: TestAuth,
  ticket: { runId: string; issuedAt?: number },
  payload: unknown,
  options: {
    submitAt?: number;
    offsetMs?: number;
    headers?: Record<string, string>;
  } = {},
): Promise<{ status: number; body: any; response: Response }> {
  if (options.submitAt !== undefined) {
    h.clock.set(options.submitAt);
  } else if (options.offsetMs !== undefined && ticket.issuedAt !== undefined) {
    h.clock.set(ticket.issuedAt + 1_801_100 + options.offsetMs);
  }
  return h.json('POST', `/api/lb/v1/runs/${ticket.runId}/result`, payload, {
    auth,
    headers: options.headers,
  });
}

export interface InsertRunArgs {
  runId?: string;
  playerId: string;
  boardKey?: string;
  status?: 'verified' | 'quarantined' | 'rejected';
  visibility?: 'public' | 'hidden';
  leaderboardEligible?: number;
  verifiedScore?: number;
  verifiedQsoCount?: number;
  normalizedScore?: number;
  durationSeconds?: number;
  startedAt?: number;
  endedAt?: number;
  submittedAt?: number;
  packHash?: string;
  stationCallsign?: string;
  stationContinent?: string;
  riskScore?: number | null;
  riskFlags?: string | null;
  quarantinedAt?: number | null;
  reviewAction?: string | null;
  ticketId?: string;
  initialStatus?: string;
  packLength?: number;
  maxScore?: number;
  payloadSha256?: string;
  detailKey?: string | null;
  detailExpiresAt?: number | null;
  bindingVersion?: number;
  manifestVersion?: number;
  finishedAtMs?: number;
  rejectReason?: string | null;
}

export async function insertRunRow(
  h: TestHarness,
  args: InsertRunArgs,
): Promise<string> {
  const boardKey = args.boardKey ?? (await canonicalBoardKey());
  const runId = args.runId ?? `run_${randomHex(32)}`;
  const durationSeconds = args.durationSeconds ?? DURATION_SECONDS;
  const startedAt = args.startedAt ?? h.clock.now() - 2_000_000;
  const endedAt = args.endedAt ?? startedAt + durationSeconds * 1000;
  const status = args.status ?? 'verified';
  const payloadSha =
    args.payloadSha256 ??
    (await import('../../src/protocol/crypto.ts')).sha256Hex(
      `payload:${runId}`,
    );
  await dbRun(
    h.db,
    `INSERT INTO runs (
       id, player_id, ticket_id, contest_id, mode_id, difficulty_id, duration_seconds,
       station_callsign, station_continent, accent_id, binding_version, leaderboard_eligible,
       initial_status, status, visibility, finished_at_ms, verified_score, verified_qso_count,
       normalized_score, pack_hash, pack_object_key, pack_length, max_score,
       content_version, ruleset_version, generator_version, seed_pool_version, manifest_version,
       board_key, reject_reason, risk_score, risk_flags, evidence_json, quarantined_at,
       review_action, consent_version, started_at, ended_at, submitted_at, payload_sha256,
       detail_key, detail_expires_at
     ) VALUES (
       ?, ?, ?, 'CQ-WPX', 'run', 'standard', ?,
       ?, ?, 'auto', ?, ?,
       ?, ?, ?, ?, ?, ?,
       ?, ?, NULL, ?, ?,
       '2026-12-15.v1', 1, 1, 1, ?,
       ?, ?, ?, ?, NULL, ?,
       ?, '2026-12-15', ?, ?, ?, ?,
       ?, ?
     )`,
    runId,
    args.playerId,
    args.ticketId ?? `tkt_${runId.slice(4)}`,
    durationSeconds,
    args.stationCallsign ?? 'JA1ABC',
    args.stationContinent ?? 'AS',
    args.bindingVersion ?? 1,
    args.leaderboardEligible ?? 1,
    args.initialStatus ?? status,
    status,
    args.visibility ?? 'public',
    args.finishedAtMs ?? 1_800_000,
    args.verifiedScore ?? 0,
    args.verifiedQsoCount ?? 1,
    args.normalizedScore ?? 0,
    args.packHash ?? `pack_${runId.slice(4)}`,
    args.packLength ?? 6,
    args.maxScore ?? 84,
    args.manifestVersion ?? 1,
    boardKey,
    args.rejectReason ?? null,
    args.riskScore ?? null,
    args.riskFlags ?? null,
    args.quarantinedAt ?? (status === 'quarantined' ? startedAt + 1000 : null),
    args.reviewAction ?? null,
    startedAt,
    endedAt,
    args.submittedAt ?? endedAt + 1000,
    payloadSha,
    args.detailKey ?? null,
    args.detailExpiresAt ?? null,
  );
  return runId;
}

export async function recomputeRun(
  h: TestHarness,
  playerId: string,
  boardKey: string,
  endedAt: number,
): Promise<void> {
  await dbBatch(
    h.db,
    recomputeForEndedAt(playerId, boardKey, endedAt, h.clock.now()),
  );
}

export async function recomputePlayerAll(
  h: TestHarness,
  playerId: string,
  boardKey: string,
  endedAt: number,
): Promise<void> {
  const windows = windowKeysForEndedAt(endedAt);
  void windows;
  await recomputeRun(h, playerId, boardKey, endedAt);
}
