// Ticket issuance (single conditional insert gate + external issue ledger),
// start, abandon, lazy expiry and quota/currentTicket integration.

import type { AppConfig } from '../config.ts';
import {
  changesOf,
  dbBatch,
  dbFirst,
  dbRun,
  isConstraintError,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import { resolveContinent } from '../domain/continent.ts';
import { loadEffectiveFlags, loadRuntimeFlagMap } from '../domain/flags.ts';
import type { OutboxRow, PlayerRow, TicketRow } from '../domain/models.ts';
import { confirmOutboxByTicketId } from '../domain/outbox.ts';
import { issueCohort, playerRefHmac } from '../domain/refs.ts';
import { assertPlayerNotPending, requireAuth } from '../http/auth.ts';
import { assertExactKeys, readJsonObject } from '../http/body.ts';
import {
  jsonResponse,
  ProblemError,
  pendingResponse,
} from '../http/problem.ts';
import { checkRateLimit, incrementDailyCounter } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { dayKey, nextUtcMidnight } from '../protocol/board.ts';
import { HEX32_RE } from '../protocol/constants.ts';
import { sha256Hex } from '../protocol/crypto.ts';
import { deriveEventId, prepareOutbox } from '../settlement/summary.ts';
import { verifyManifestForIssue } from '../trust/manifest.ts';
import {
  getQuotaSummary,
  lazyExpirePlayerTickets,
  quotaLimitForPlayer,
  ticketView,
} from './quota.ts';
import {
  computeSupplyStatus,
  getAvailableCountForContinent,
  supplyGateForContinent,
} from './supply.ts';

function errRetryNextMidnight(now: number): number {
  return Math.max(1, Math.ceil((nextUtcMidnight(now) - now) / 1000));
}

async function requireIssuablePlayer(
  runtime: AppRuntime,
  player: PlayerRow,
): Promise<void> {
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  if (player.claim_only === 1) {
    throw new ProblemError(403, 'claim_only_account');
  }
  if (!player.station_callsign) {
    throw new ProblemError(403, 'claim_only_account');
  }
  if (player.consent_version !== runtime.config.consentVersion) {
    throw new ProblemError(403, 'conflict', {
      detail: 'consent version not current',
      extra: { reason: 'consent_required' },
    });
  }
}

async function findExistingAttempt(
  runtime: AppRuntime,
  playerId: string,
  issueAttemptId: string,
): Promise<TicketRow | null> {
  return dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE player_id = ? AND issue_attempt_id = ?',
    playerId,
    issueAttemptId,
  );
}

async function findTicketById(
  runtime: AppRuntime,
  ticketId: string,
): Promise<TicketRow | null> {
  return dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticketId,
  );
}

function buildLedgerEvent(
  runtime: AppRuntime,
  ticket: TicketRow,
  player: PlayerRow,
  playerRef: string,
): {
  eventId: string;
  ticketId: string;
  packHash: string;
  issueAttemptId: string;
  playerRef: string;
  reservedAt: number;
  quotaDay: string;
  cohort: 'new' | 'old' | 'whitelist';
  partition: string;
  createdAt: number;
  seq: number;
} {
  const cohort = issueCohort(player, ticket.quota_day);
  return {
    eventId: `evt_${ticket.id.slice(4)}`,
    ticketId: ticket.id,
    packHash: ticket.pack_hash,
    issueAttemptId: ticket.issue_attempt_id,
    playerRef,
    reservedAt: ticket.reserved_at,
    quotaDay: ticket.quota_day,
    cohort,
    partition: cohort,
    createdAt: ticket.reserved_at,
    seq: ticket.reserved_at,
  };
}

async function confirmTicketIssuance(
  runtime: AppRuntime,
  ticket: TicketRow,
): Promise<TicketRow> {
  const config = runtime.config;
  const now = runtime.now;
  if (now > ticket.reservation_expires_at) {
    await lazyExpirePlayerTickets(runtime.db, ticket.player_id, now, config);
    throw new ProblemError(410, 'ticket_expired');
  }
  const issuedAt = now;
  const expiresAt =
    issuedAt +
    config.startGraceMs +
    config.versions.durationSeconds * 1000 +
    config.submitGraceMs;
  const today = dayKey(now);
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    ticket.player_id,
  );
  if (!player) throw new ProblemError(503, 'not_committed');
  const cohort = issueCohort(player, ticket.quota_day);
  const confirmStatements: SqlStatement[] = [
    stmt(
      `UPDATE tickets
       SET issued_at = ?, ledger_confirmed_at = ?, expires_at = ?
       WHERE id = ? AND status = 'open' AND ledger_confirmed_at IS NULL
         AND reservation_expires_at >= ?`,
      issuedAt,
      issuedAt,
      expiresAt,
      ticket.id,
      now,
    ),
    stmt(
      `INSERT INTO ledger_issued_packs (pack_hash, ticket_id, updated_at)
       SELECT pack_hash, id, ? FROM tickets
       WHERE id = ? AND ledger_confirmed_at IS NOT NULL
       ON CONFLICT(pack_hash) DO NOTHING`,
      now,
      ticket.id,
    ),
    stmt(
      `INSERT INTO ledger_issued_attempts (player_id, issue_attempt_id, ticket_id, pack_hash)
       SELECT player_id, issue_attempt_id, id, pack_hash FROM tickets
       WHERE id = ? AND ledger_confirmed_at IS NOT NULL
       ON CONFLICT(player_id, issue_attempt_id) DO NOTHING`,
      ticket.id,
    ),
    stmt(
      `INSERT INTO player_quota_high_water (player_id, utc_day, count, updated_at)
       SELECT player_id, quota_day,
              (SELECT COUNT(*) FROM tickets WHERE player_id = ? AND quota_day = ?),
              ?
       FROM tickets
       WHERE id = ? AND ledger_confirmed_at IS NOT NULL
       ON CONFLICT(player_id, utc_day)
       DO UPDATE SET count = MAX(player_quota_high_water.count, excluded.count),
                     updated_at = excluded.updated_at`,
      ticket.player_id,
      ticket.quota_day,
      now,
      ticket.id,
    ),
    stmt(
      `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
       SELECT ?, 'issue', 'global',
              COALESCE((SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'issue' AND partition = 'global'), 0),
              ?
       WHERE EXISTS (SELECT 1 FROM tickets WHERE id = ? AND ledger_confirmed_at IS NOT NULL)
       ON CONFLICT(utc_day, scope, partition)
       DO UPDATE SET count = MAX(daily_budget_high_water.count, excluded.count),
                     updated_at = excluded.updated_at`,
      ticket.quota_day,
      ticket.quota_day,
      now,
      ticket.id,
    ),
    stmt(
      `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
       SELECT ?, 'issue', ?,
              COALESCE((SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'issue' AND partition = ?), 0),
              ?
       WHERE EXISTS (SELECT 1 FROM tickets WHERE id = ? AND ledger_confirmed_at IS NOT NULL)
       ON CONFLICT(utc_day, scope, partition)
       DO UPDATE SET count = MAX(daily_budget_high_water.count, excluded.count),
                     updated_at = excluded.updated_at`,
      ticket.quota_day,
      cohort,
      ticket.quota_day,
      cohort,
      now,
      ticket.id,
    ),
  ];
  void today;
  await dbBatch(runtime.db, confirmStatements);
  const refreshed = await findTicketById(runtime, ticket.id);
  if (!refreshed || refreshed.ledger_confirmed_at === null) {
    const check = await findTicketById(runtime, ticket.id);
    if (check && check.status === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    throw new ProblemError(503, 'not_committed');
  }
  return refreshed;
}

async function repairUnconfirmedAttempt(
  runtime: AppRuntime,
  player: PlayerRow,
  ticket: TicketRow,
): Promise<Response> {
  if (runtime.now > ticket.reservation_expires_at) {
    await lazyExpirePlayerTickets(
      runtime.db,
      ticket.player_id,
      runtime.now,
      runtime.config,
    );
    throw new ProblemError(410, 'ticket_expired');
  }
  const playerRef = await playerRefHmac(runtime.config, player.id);
  const event = buildLedgerEvent(runtime, ticket, player, playerRef);
  try {
    await runtime.external.issueLedger.append(event);
  } catch {
    throw new ProblemError(503, 'not_committed');
  }
  const confirmed = await confirmTicketIssuance(runtime, ticket);
  return jsonResponse(ticketView(confirmed, runtime.config), 200);
}

async function respondForExistingAttempt(
  runtime: AppRuntime,
  player: PlayerRow,
  ticket: TicketRow,
): Promise<Response> {
  if (ticket.ledger_confirmed_at === null) {
    return repairUnconfirmedAttempt(runtime, player, ticket);
  }
  if (ticket.status === 'open') {
    return jsonResponse(ticketView(ticket, runtime.config), 200);
  }
  return throwTerminalTicketError(ticket);
}

function throwTerminalTicketError(ticket: TicketRow): never {
  switch (ticket.status) {
    case 'expired':
      throw new ProblemError(410, 'ticket_expired');
    case 'voided':
      throw new ProblemError(410, 'ticket_voided');
    case 'frozen':
      throw new ProblemError(503, 'outcome_unknown');
    case 'consumed':
      if (ticket.consumed_reason === 'abandoned') {
        throw new ProblemError(409, 'abandoned');
      }
      throw new ProblemError(409, 'ticket_already_consumed');
    default:
      throw new ProblemError(409, 'conflict');
  }
}

export async function handleIssueTicket(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  const config = runtime.config;
  const flags = await loadEffectiveFlags(runtime.db, config);
  const runtimeFlags = await loadRuntimeFlagMap(runtime.db);
  if (runtimeFlags.get('settlement_frozen') === 'true') {
    throw new ProblemError(503, 'service_frozen');
  }
  if (flags.readonly || !flags.issue) {
    throw new ProblemError(503, 'service_frozen');
  }
  await requireIssuablePlayer(runtime, player);
  await checkRateLimit(
    runtime.db,
    config,
    'ticket_issue',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: player.id },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
  });
  assertExactKeys(body, ['issueAttemptId']);
  if (
    typeof body.issueAttemptId !== 'string' ||
    !HEX32_RE.test(body.issueAttemptId)
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'issueAttemptId invalid',
    });
  }
  const issueAttemptId = body.issueAttemptId;

  await lazyExpirePlayerTickets(runtime.db, player.id, runtime.now, config);
  const existing = await findExistingAttempt(
    runtime,
    player.id,
    issueAttemptId,
  );
  if (existing) {
    return respondForExistingAttempt(runtime, player, existing);
  }

  const stationCallsign = player.station_callsign;
  if (!stationCallsign) {
    throw new ProblemError(403, 'claim_only_account');
  }
  const continent = resolveContinent(stationCallsign);
  if (!continent) {
    throw new ProblemError(409, 'conflict', { detail: 'continent unknown' });
  }
  if (config.issueNewManifestVersions.length === 0) {
    throw new ProblemError(503, 'manifest_untrusted', {
      detail: 'no issue_new manifest version configured',
    });
  }
  for (const version of config.issueNewManifestVersions) {
    const manifestCheck = await verifyManifestForIssue(
      runtime.trustRuntime,
      config,
      version,
      runtime.now,
    );
    if (!manifestCheck.ok) {
      throw new ProblemError(503, manifestCheck.code);
    }
  }

  const supply = await computeSupplyStatus(runtime.db, runtime.now, config);
  const gate = supplyGateForContinent(supply, continent);
  if (gate.frozen) {
    throw new ProblemError(503, 'service_frozen');
  }
  const today = dayKey(runtime.now);
  const cohort = issueCohort(player, today);
  if (gate.stopNewAccounts && cohort === 'new') {
    throw new ProblemError(429, 'supply_restricted', { retryAfter: 3600 });
  }

  const quotaLimit = quotaLimitForPlayer(player, config, runtime.now);
  const maxDaily = config.budgetDau * 3;
  const globalLimit = Math.max(
    0,
    Math.min(
      maxDaily,
      Math.floor(supply.globalAvailable / config.availableReserveDivisor),
    ),
  );
  const partitionCap = config.budgetPartitionCaps[cohort];
  const partitionLimit =
    partitionCap !== undefined
      ? Math.min(globalLimit, partitionCap)
      : globalLimit;

  const ticketId = `tkt_${(await sha256Hex(`tkt:${runtime.now}:${player.id}:${issueAttemptId}`)).slice(0, 32)}`;
  const runId = `run_${(await sha256Hex(`run:${runtime.now}:${player.id}:${issueAttemptId}`)).slice(0, 32)}`;
  const reservedAt = runtime.now;
  const reservationExpiresAt = reservedAt + config.reservationTtlMs;
  const v = config.versions;
  const manifestVersions = config.issueNewManifestVersions;
  const manifestPlaceholders = manifestVersions.map(() => '?').join(', ');

  const insertSql = `INSERT INTO tickets (
     id, player_id, run_id, issue_attempt_id, contest_id, mode_id, difficulty_id, duration_seconds,
     station_callsign, station_continent, question_seed, audio_seed, variant_nonce, accent_id,
     binding_version, consent_version, pack_hash, pack_object_key, pack_length, max_score,
     manifest_version, ruleset_version, generator_version, content_version, seed_pool_version,
     status, malformed_attempts, reserved_at, quota_day, reservation_expires_at
   )
   SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, sp.question_seed, sp.audio_seed, sp.variant_nonce, 'auto',
          ?, ?, sp.pack_hash, sp.pack_object_key, sp.pack_length, sp.max_score,
          sp.manifest_version, sp.ruleset_version, sp.generator_version, sp.content_version, sp.seed_pool_version,
          'open', 0, ?, ?, ?
   FROM seed_pool sp
   WHERE sp.status = 'available'
     AND sp.contest_id = ? AND sp.mode_id = ? AND sp.difficulty_id = ?
     AND sp.ruleset_version = ? AND sp.content_version = ? AND sp.generator_version = ? AND sp.seed_pool_version = ?
     AND sp.station_continent = ?
     AND sp.manifest_version IN (${manifestPlaceholders})
     AND sp.manifest_version >= ?
     AND NOT EXISTS (SELECT 1 FROM ledger_issued_packs lip WHERE lip.pack_hash = sp.pack_hash)
     AND NOT EXISTS (SELECT 1 FROM tickets tx WHERE tx.pack_hash = sp.pack_hash)
     AND NOT EXISTS (SELECT 1 FROM tickets topen WHERE topen.player_id = ? AND topen.status = 'open')
     AND NOT EXISTS (SELECT 1 FROM tickets tatt WHERE tatt.player_id = ? AND tatt.issue_attempt_id = ?)
     AND NOT EXISTS (SELECT 1 FROM ledger_issued_attempts la WHERE la.player_id = ? AND la.issue_attempt_id = ?)
     AND EXISTS (SELECT 1 FROM players p WHERE p.id = ? AND p.status = 'active' AND p.claim_only = 0 AND p.binding_version = ? AND p.consent_version = ? AND p.station_callsign = ?)
     AND (SELECT MAX(x) FROM (
          SELECT COUNT(*) AS x FROM tickets tq WHERE tq.player_id = ? AND tq.quota_day = ?
          UNION ALL
          SELECT COALESCE((SELECT count FROM player_quota_high_water pq WHERE pq.player_id = ? AND pq.utc_day = ?), 0) AS x
        )) < ?
     AND (SELECT MAX(x) FROM (
          SELECT COALESCE((SELECT count FROM daily_budget_counters dbc WHERE dbc.utc_day = ? AND dbc.scope = 'issue' AND dbc.partition = 'global'), 0) AS x
          UNION ALL
          SELECT COALESCE((SELECT count FROM daily_budget_high_water dbh WHERE dbh.utc_day = ? AND dbh.scope = 'issue' AND dbh.partition = 'global'), 0) AS x
        )) < ?
     AND (SELECT MAX(x) FROM (
          SELECT COALESCE((SELECT count FROM daily_budget_counters dbcp WHERE dbcp.utc_day = ? AND dbcp.scope = 'issue' AND dbcp.partition = ?), 0) AS x
          UNION ALL
          SELECT COALESCE((SELECT count FROM daily_budget_high_water dbhp WHERE dbhp.utc_day = ? AND dbhp.scope = 'issue' AND dbhp.partition = ?), 0) AS x
        )) < ?
   ORDER BY sp.pick_rank ASC
   LIMIT 1`;

  const insertParams: unknown[] = [
    ticketId,
    player.id,
    runId,
    issueAttemptId,
    v.contestId,
    v.modeId,
    v.difficultyId,
    v.durationSeconds,
    stationCallsign,
    continent,
    player.binding_version,
    config.consentVersion,
    reservedAt,
    today,
    reservationExpiresAt,
    v.contestId,
    v.modeId,
    v.difficultyId,
    v.rulesetVersion,
    v.contentVersion,
    v.generatorVersion,
    v.seedPoolVersion,
    continent,
    ...manifestVersions,
    config.minManifestVersion,
    player.id,
    player.id,
    issueAttemptId,
    player.id,
    issueAttemptId,
    player.id,
    player.binding_version,
    config.consentVersion,
    stationCallsign,
    player.id,
    today,
    player.id,
    today,
    quotaLimit,
    today,
    today,
    globalLimit,
    today,
    cohort,
    today,
    cohort,
    partitionLimit,
  ];

  const statements: SqlStatement[] = [
    stmt(insertSql, ...insertParams),
    stmt(
      `UPDATE seed_pool SET status = 'issued', issued_at = ?
       WHERE status = 'available' AND pack_hash = (SELECT pack_hash FROM tickets WHERE id = ?)`,
      runtime.now,
      ticketId,
    ),
    stmt(
      `INSERT INTO daily_budget_counters (utc_day, scope, partition, count, updated_at)
       SELECT ?, 'issue', 'global', 1, ?
       WHERE EXISTS (SELECT 1 FROM tickets WHERE id = ?)
       ON CONFLICT(utc_day, scope, partition)
       DO UPDATE SET count = daily_budget_counters.count + 1, updated_at = excluded.updated_at`,
      today,
      runtime.now,
      ticketId,
    ),
    stmt(
      `INSERT INTO daily_budget_counters (utc_day, scope, partition, count, updated_at)
       SELECT ?, 'issue', ?, 1, ?
       WHERE EXISTS (SELECT 1 FROM tickets WHERE id = ?)
       ON CONFLICT(utc_day, scope, partition)
       DO UPDATE SET count = daily_budget_counters.count + 1, updated_at = excluded.updated_at`,
      today,
      cohort,
      runtime.now,
      ticketId,
    ),
  ];

  let constraintConflict = false;
  try {
    await dbBatch(runtime.db, statements);
  } catch (err) {
    if (!isConstraintError(err)) {
      throw new ProblemError(503, 'not_committed');
    }
    constraintConflict = true;
  }

  let ticket = await findTicketById(runtime, ticketId);
  if (!ticket) {
    const concurrent = await findExistingAttempt(
      runtime,
      player.id,
      issueAttemptId,
    );
    if (concurrent) {
      return respondForExistingAttempt(runtime, player, concurrent);
    }
    await classifyIssueFailure(
      runtime,
      player,
      continent,
      today,
      quotaLimit,
      globalLimit,
      partitionLimit,
    );
  }
  const inserted = ticket as TicketRow;
  if (inserted.player_id !== player.id) {
    throw new ProblemError(503, 'not_committed');
  }
  // External issue ledger append is required BEFORE returning any ticket.
  const playerRef = await playerRefHmac(config, player.id);
  const event = buildLedgerEvent(runtime, inserted, player, playerRef);
  try {
    await runtime.external.issueLedger.append(event);
  } catch {
    throw new ProblemError(503, 'not_committed');
  }
  ticket = await confirmTicketIssuance(runtime, inserted);
  return jsonResponse(
    ticketView(ticket, config),
    constraintConflict ? 200 : 201,
  );
}

async function classifyIssueFailure(
  runtime: AppRuntime,
  player: PlayerRow,
  continent: string,
  today: string,
  quotaLimit: number,
  globalLimit: number,
  partitionLimit: number,
): Promise<never> {
  const open = await dbFirst<{ id: string }>(
    runtime.db,
    `SELECT id FROM tickets WHERE player_id = ? AND status = 'open' LIMIT 1`,
    player.id,
  );
  if (open) throw new ProblemError(409, 'open_ticket_exists');
  const quota = await getQuotaSummary(
    runtime.db,
    player,
    runtime.config,
    runtime.now,
  );
  if (quota.used >= quotaLimit) {
    throw new ProblemError(429, 'player_quota_exhausted', {
      retryAfter: errRetryNextMidnight(runtime.now),
    });
  }
  const freshPlayer = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    player.id,
  );
  if (
    !freshPlayer ||
    freshPlayer.status !== 'active' ||
    freshPlayer.binding_version !== player.binding_version ||
    freshPlayer.station_callsign !== player.station_callsign
  ) {
    throw new ProblemError(409, 'ticket_binding_conflict');
  }
  const cohort = issueCohort(freshPlayer, today);
  const budgetRows = await runtime.db
    .prepare(
      `SELECT MAX(count) AS used FROM (
         SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'issue' AND partition = 'global'
         UNION ALL
         SELECT count FROM daily_budget_high_water WHERE utc_day = ? AND scope = 'issue' AND partition = 'global'
       )`,
    )
    .bind(today, today)
    .first<{ used: number | null }>();
  const globalUsed = budgetRows?.used ?? 0;
  if (globalUsed >= globalLimit) {
    throw new ProblemError(429, 'budget_exhausted', {
      retryAfter: errRetryNextMidnight(runtime.now),
    });
  }
  const partRow = await runtime.db
    .prepare(
      `SELECT MAX(count) AS used FROM (
         SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'issue' AND partition = ?
         UNION ALL
         SELECT count FROM daily_budget_high_water WHERE utc_day = ? AND scope = 'issue' AND partition = ?
       )`,
    )
    .bind(today, cohort, today, cohort)
    .first<{ used: number | null }>();
  if ((partRow?.used ?? 0) >= partitionLimit) {
    throw new ProblemError(429, 'budget_exhausted', {
      retryAfter: errRetryNextMidnight(runtime.now),
    });
  }
  const available = await getAvailableCountForContinent(
    runtime.db,
    runtime.config,
    continent,
  );
  if (available === 0) {
    throw new ProblemError(429, 'pool_exhausted', { retryAfter: 300 });
  }
  throw new ProblemError(429, 'pool_exhausted', { retryAfter: 300 });
}

export async function handleStartTicket(
  runtime: AppRuntime,
  request: Request,
  ticketId: string,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  const config = runtime.config;
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    config,
    'ticket_start',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: player.id },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
    allowEmpty: true,
  });
  assertExactKeys(body, [], []);
  await lazyExpirePlayerTickets(runtime.db, player.id, runtime.now, config);
  let ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ? AND player_id = ?',
    ticketId,
    player.id,
  );
  if (!ticket) throw new ProblemError(404, 'not_found');
  if (ticket.status !== 'open') {
    if (ticket.status === 'consumed' && ticket.started_at !== null) {
      // already started then consumed: terminal conflict
      throwTerminalTicketError(ticket);
    }
    throwTerminalTicketError(ticket);
  }
  if (ticket.ledger_confirmed_at === null || ticket.issued_at === null) {
    throw new ProblemError(409, 'ticket_not_ready');
  }
  const now = runtime.now;
  if (ticket.started_at !== null) {
    if (ticket.expires_at === null || now > ticket.expires_at) {
      await lazyExpirePlayerTickets(runtime.db, player.id, now, config);
      throw new ProblemError(410, 'ticket_expired');
    }
    return jsonResponse({
      ticketId: ticket.id,
      runId: ticket.run_id,
      startedAt: ticket.started_at,
      serverNow: now,
      expiresAt: ticket.expires_at,
    });
  }
  if (now < ticket.issued_at) {
    throw new ProblemError(409, 'ticket_not_ready');
  }
  if (now > ticket.issued_at + config.startGraceMs) {
    await lazyExpirePlayerTickets(runtime.db, player.id, now, config);
    throw new ProblemError(410, 'ticket_expired');
  }
  const update = await dbRun(
    runtime.db,
    `UPDATE tickets SET started_at = ?
     WHERE id = ? AND player_id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL
       AND started_at IS NULL AND issued_at IS NOT NULL
       AND issued_at <= ? AND issued_at + ? >= ?
       AND binding_version = ?
       AND EXISTS (SELECT 1 FROM players p WHERE p.id = ? AND p.status = 'active' AND p.binding_version = tickets.binding_version)`,
    now,
    ticket.id,
    player.id,
    now,
    config.startGraceMs,
    now,
    ticket.binding_version,
    player.id,
  );
  if (changesOf(update) !== 1) {
    const refreshed = await dbFirst<TicketRow>(
      runtime.db,
      'SELECT * FROM tickets WHERE id = ? AND player_id = ?',
      ticketId,
      player.id,
    );
    if (!refreshed) throw new ProblemError(404, 'not_found');
    if (refreshed.status === 'open' && refreshed.started_at !== null) {
      if (refreshed.expires_at !== null && now <= refreshed.expires_at) {
        return jsonResponse({
          ticketId: refreshed.id,
          runId: refreshed.run_id,
          startedAt: refreshed.started_at,
          serverNow: now,
          expiresAt: refreshed.expires_at,
        });
      }
      throw new ProblemError(410, 'ticket_expired');
    }
    if (refreshed.status === 'expired') {
      throw new ProblemError(410, 'ticket_expired');
    }
    if (refreshed.status === 'open') {
      throw new ProblemError(409, 'ticket_binding_conflict');
    }
    throwTerminalTicketError(refreshed);
  }
  ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticket.id,
  );
  if (!ticket || ticket.started_at === null) {
    throw new ProblemError(503, 'not_committed');
  }
  return jsonResponse({
    ticketId: ticket.id,
    runId: ticket.run_id,
    startedAt: ticket.started_at,
    serverNow: now,
    expiresAt: ticket.expires_at,
  });
}

export async function handleAbandonTicket(
  runtime: AppRuntime,
  request: Request,
  ticketId: string,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  const config = runtime.config;
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    config,
    'ticket_abandon',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: player.id },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
    allowEmpty: true,
  });
  assertExactKeys(body, ['reason', 'precheckReason'], []);
  const reason = body.reason ?? 'user';
  if (reason !== 'user' && reason !== 'precheck_fail') {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'reason invalid',
    });
  }
  if (
    body.precheckReason !== undefined &&
    (typeof body.precheckReason !== 'string' ||
      body.precheckReason.length === 0 ||
      body.precheckReason.length > 64)
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'precheckReason invalid',
    });
  }
  if (reason === 'precheck_fail') {
    // Alerts/audit only; never auto-disables issuance.
    await incrementDailyCounter(
      runtime.db,
      config,
      'precheck_fail',
      'all',
      runtime.now,
    );
  }
  await lazyExpirePlayerTickets(runtime.db, player.id, runtime.now, config);
  const ticket = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ? AND player_id = ?',
    ticketId,
    player.id,
  );
  if (!ticket) throw new ProblemError(404, 'not_found');
  if (ticket.status === 'consumed' && ticket.consumed_reason === 'abandoned') {
    const confirm = await confirmOutboxByTicketId(runtime, ticket.id);
    if (confirm.status === 'confirmed') {
      return jsonResponse(
        {
          ticketId: ticket.id,
          status: 'consumed',
          consumedReason: 'abandoned',
        },
        200,
      );
    }
    if (confirm.status === 'conflict') {
      throw new ProblemError(503, 'outcome_unknown');
    }
    const pending = pendingResponse(30);
    void pending;
    const response = jsonResponse(
      {
        ticketId: ticket.id,
        status: 'consumed',
        consumedReason: 'abandoned',
      },
      202,
      { 'retry-after': '30' },
    );
    return response;
  }
  if (ticket.status !== 'open') {
    throwTerminalTicketError(ticket);
  }
  if (ticket.ledger_confirmed_at === null) {
    throw new ProblemError(409, 'ticket_not_ready');
  }
  const eventId = await deriveEventId('abandon', ticket.id);
  const summary = {
    eventType: 'abandoned',
    runId: ticket.run_id,
    ticketId: ticket.id,
    playerId: player.id,
    playerRef: await playerRefHmac(config, player.id),
    quotaDay: ticket.quota_day,
    packHash: ticket.pack_hash,
    reason,
    consumedAt: runtime.now,
  };
  const prepared = await prepareOutbox(runtime, eventId, summary, runtime.now);
  const batchStatements: SqlStatement[] = [
    stmt(
      `UPDATE tickets SET status = 'consumed', consumed_reason = 'abandoned', consumed_at = ?
       WHERE id = ? AND player_id = ? AND status = 'open' AND ledger_confirmed_at IS NOT NULL`,
      runtime.now,
      ticket.id,
      player.id,
    ),
    stmt(
      `INSERT INTO settlement_outbox
         (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
       SELECT run_id, id, ?, ?, ?, 'abandoned', ?, NULL
       FROM tickets
       WHERE id = ? AND status = 'consumed' AND consumed_reason = 'abandoned'
       ON CONFLICT(run_id) DO NOTHING`,
      prepared.eventId,
      prepared.digest,
      prepared.encryptedSummary,
      runtime.now,
      ticket.id,
    ),
  ];
  try {
    await dbBatch(runtime.db, batchStatements);
  } catch {
    throw new ProblemError(503, 'not_committed');
  }
  const updated = await dbFirst<TicketRow>(
    runtime.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticket.id,
  );
  if (!updated) throw new ProblemError(503, 'not_committed');
  if (updated.status === 'open') {
    throw new ProblemError(503, 'not_committed');
  }
  if (
    updated.status !== 'consumed' ||
    updated.consumed_reason !== 'abandoned'
  ) {
    throwTerminalTicketError(updated);
  }
  const outbox = await dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
    ticket.id,
  );
  const confirm = await confirmOutboxByTicketId(runtime, ticket.id);
  void outbox;
  const responseBody = {
    ticketId: ticket.id,
    status: 'consumed',
    consumedReason: 'abandoned',
  };
  if (confirm.status === 'conflict') {
    throw new ProblemError(503, 'outcome_unknown');
  }
  return jsonResponse(responseBody, 202, { 'retry-after': '30' });
}

export async function handleSupplyStatusForAdmin(
  runtime: AppRuntime,
): Promise<Response> {
  const status = await computeSupplyStatus(
    runtime.db,
    runtime.now,
    runtime.config,
  );
  return jsonResponse(status);
}
