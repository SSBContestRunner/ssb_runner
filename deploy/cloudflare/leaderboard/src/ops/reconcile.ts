// D1 snapshot restore reconciliation (stage 13 §2.2). Requires a read-only freeze;
// rebuilds ledger projections, replays security and settlement logs conservatively,
// freezes open tickets, recomputes boards and reports unresolved items.

import {
  changesOf,
  dbAll,
  dbBatch,
  dbFirst,
  dbRun,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import { auditInsertStatement } from '../domain/audit.ts';
import { loadEffectiveFlags } from '../domain/flags.ts';
import type { PlayerRow, RunRow } from '../domain/models.ts';
import { playerRefHmac } from '../domain/refs.ts';
import { ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import {
  bumpCacheEpochStatement,
  rebuildAllBoards,
} from '../leaderboard/recompute.ts';
import { TOMBSTONE_RETENTION_MS } from '../lifecycle/callsign.ts';
import { randomId, sha256Hex } from '../protocol/crypto.ts';
import { decodePackBytes, packHashOf } from '../protocol/pack.ts';
import { buildRunInsert } from '../settlement/reject.ts';
import { decryptOutboxSummary, digestSummary } from '../settlement/summary.ts';
import { loadManifestDocument } from '../trust/manifest.ts';

export interface ReconcileReport {
  issuedPacksBlocked: number;
  attemptsRestored: number;
  quotaHighWater: number;
  budgetHighWater: number;
  frozenTickets: number;
  replayedOutcomes: number;
  unresolved: string[];
  boardsRebuilt: number;
}

function parseSummaryField<T>(
  summary: Record<string, unknown>,
  key: string,
): T | null {
  const value = summary[key];
  if (value === undefined || value === null) return null;
  return value as T;
}

async function applySecurityEvents(
  runtime: AppRuntime,
  events: Awaited<ReturnType<AppRuntime['external']['securityLog']['list']>>,
  unresolved: string[],
): Promise<void> {
  const groups = new Map<
    string,
    {
      intent?: (typeof events)[number];
      committed?: (typeof events)[number];
      aborted?: (typeof events)[number];
      ts: number;
    }
  >();
  for (const event of events) {
    const group = groups.get(event.eventId) ?? {
      ts: event.ts,
    };
    if (event.phase === 'intent') group.intent = event;
    else if (event.phase === 'committed') group.committed = event;
    else group.aborted = event;
    group.ts = Math.min(group.ts, event.ts);
    groups.set(event.eventId, group);
  }
  const ordered = [...groups.values()].sort((a, b) => a.ts - b.ts);
  const statements: SqlStatement[] = [];
  const credentialTypes = new Set([
    'token_rotate',
    'token_revoke',
    'recover',
    'recovery_code_rotate',
    'reset_recovery',
  ]);
  const looseningTypes = new Set([
    'delete_cancel',
    'unban',
    'run_unhide',
    'admin_unhide',
    'hide_callsign_shown',
    'tombstone_remove',
    'unfreeze',
  ]);
  const tightenings = new Set([
    'delete_request',
    'purge',
    'run_hide',
    'admin_hide',
    'ban',
    'tombstone_create',
    'eligibility_revoke',
  ]);
  for (const group of ordered) {
    if (group.aborted && !group.committed) continue;
    const event = group.committed ?? group.intent;
    if (!event) continue;
    const intentOnly = !group.committed;
    if (intentOnly) {
      if (credentialTypes.has(event.type)) {
        // Intent-only credential changes conservatively invalidate credentials.
        const invalidHash = await sha256Hex(`invalidated:${event.eventId}`);
        const version = event.version ?? 0;
        if (event.type === 'token_rotate' || event.type === 'token_revoke') {
          statements.push(
            stmt(
              `UPDATE players SET token_hash = ?, token_expires_at = 0, token_version = MAX(token_version, ?)
               WHERE id = ? AND token_version < ?`,
              invalidHash,
              version,
              event.playerId,
              version,
            ),
          );
        } else {
          const invalidRecovery = await sha256Hex(
            `invalidated:recovery:${event.eventId}`,
          );
          statements.push(
            stmt(
              `UPDATE players SET token_hash = ?, token_expires_at = 0, recovery_hash = ?,
                 token_version = MAX(token_version, ?)
               WHERE id = ? AND token_version < ?`,
              invalidHash,
              invalidRecovery,
              version,
              event.playerId,
              version,
            ),
          );
        }
        continue;
      }
      if (looseningTypes.has(event.type)) continue;
      if (
        (event.type === 'review' && event.state === 'verified') ||
        (event.type === 'hide_callsign' && event.state === 'shown') ||
        (event.type === 'claim_decision' && event.state === 'approved')
      ) {
        continue;
      }
      if (
        !tightenings.has(event.type) &&
        !(event.type === 'review' && event.state === 'rejected') &&
        !(event.type === 'hide_callsign') &&
        event.type !== 'claim_release' &&
        event.type !== 'claim_grant'
      ) {
        continue;
      }
    }
    await applyOneSecurityEvent(runtime, event, statements, unresolved, {
      committed: !intentOnly,
    });
  }
  for (let i = 0; i < statements.length; i += 80) {
    await dbBatch(runtime.db, statements.slice(i, i + 80));
  }
}

async function applyOneSecurityEvent(
  runtime: AppRuntime,
  event: Awaited<
    ReturnType<AppRuntime['external']['securityLog']['list']>
  >[number],
  statements: SqlStatement[],
  unresolved: string[],
  options: { committed: boolean },
): Promise<void> {
  const now = runtime.now;
  const invalidHash = await sha256Hex(`invalidated:${event.eventId}`);
  switch (event.type) {
    case 'token_rotate':
    case 'token_revoke': {
      const version = event.version ?? 0;
      statements.push(
        stmt(
          `UPDATE players SET token_hash = ?, token_expires_at = 0, token_version = MAX(token_version, ?)
           WHERE id = ? AND token_version < ?`,
          invalidHash,
          version,
          event.playerId,
          version,
        ),
      );
      return;
    }
    case 'recover':
    case 'recovery_code_rotate':
    case 'reset_recovery': {
      const version = event.version ?? 0;
      const invalidRecovery = await sha256Hex(
        `invalidated:recovery:${event.eventId}`,
      );
      statements.push(
        stmt(
          `UPDATE players SET token_hash = ?, token_expires_at = 0, recovery_hash = ?,
             token_version = MAX(token_version, ?)
           WHERE id = ? AND token_version < ?`,
          invalidHash,
          invalidRecovery,
          version,
          event.playerId,
          version,
        ),
      );
      return;
    }
    case 'delete_request': {
      statements.push(
        stmt(
          `UPDATE players SET status = 'pending_deletion',
             delete_requested_at = COALESCE(delete_requested_at, ?),
             purge_after = MAX(COALESCE(purge_after, 0), ?)
           WHERE id = ? AND status = 'active'`,
          event.ts,
          event.ts + 7 * 86_400_000,
          event.playerId,
        ),
      );
      return;
    }
    case 'delete_cancel': {
      if (!options.committed) return;
      statements.push(
        stmt(
          `UPDATE players SET status = 'active', delete_requested_at = NULL, purge_after = NULL
           WHERE id = ? AND status = 'pending_deletion'`,
          event.playerId,
        ),
      );
      return;
    }
    case 'purge': {
      statements.push(
        stmt(
          `UPDATE players SET status = 'pending_deletion', delete_requested_at = COALESCE(delete_requested_at, ?),
             purge_after = ?
           WHERE id = ?`,
          event.ts,
          event.ts,
          event.playerId,
        ),
      );
      return;
    }
    case 'run_hide':
    case 'admin_hide': {
      const hiddenBy = event.type === 'admin_hide' ? 'admin' : 'self';
      statements.push(
        stmt(
          `UPDATE runs SET visibility = 'hidden', hidden_at = COALESCE(hidden_at, ?),
             hidden_by = COALESCE(hidden_by, ?), unhidden_at = NULL
           WHERE id = ? AND visibility = 'public'`,
          event.ts,
          hiddenBy,
          event.entityId,
        ),
      );
      return;
    }
    case 'run_unhide':
    case 'admin_unhide': {
      if (!options.committed) return;
      statements.push(
        stmt(
          `UPDATE runs SET visibility = 'public', hidden_at = NULL, hidden_by = NULL, unhidden_at = ?
           WHERE id = ? AND visibility = 'hidden'`,
          event.ts,
          event.entityId,
        ),
      );
      return;
    }
    case 'review': {
      if (event.state === 'rejected') {
        statements.push(
          stmt(
            `UPDATE runs SET status = 'rejected', review_action = 'reject',
               review_reason = COALESCE(review_reason, ?), reviewed_at = COALESCE(reviewed_at, ?)
             WHERE id = ? AND status = 'quarantined'`,
            event.reason ?? 'review_rejected',
            event.ts,
            event.entityId,
          ),
        );
      } else if (event.state === 'verified' && options.committed) {
        statements.push(
          stmt(
            `UPDATE runs SET status = 'verified', review_action = 'approve', review_reason = NULL,
               reviewed_at = COALESCE(reviewed_at, ?)
             WHERE id = ? AND status = 'quarantined'`,
            event.ts,
            event.entityId,
          ),
        );
      }
      return;
    }
    case 'ban': {
      statements.push(
        stmt(
          `UPDATE players SET status = 'banned' WHERE id = ? AND status = 'active'`,
          event.playerId,
        ),
      );
      return;
    }
    case 'unban': {
      if (!options.committed) return;
      statements.push(
        stmt(
          `UPDATE players SET status = 'active' WHERE id = ? AND status = 'banned'`,
          event.playerId,
        ),
      );
      return;
    }
    case 'hide_callsign': {
      if (event.state === 'hidden') {
        statements.push(
          stmt(
            'UPDATE players SET hide_callsign = 1 WHERE id = ?',
            event.playerId,
          ),
        );
      } else if (event.state === 'shown' && options.committed) {
        statements.push(
          stmt(
            'UPDATE players SET hide_callsign = 0 WHERE id = ?',
            event.playerId,
          ),
        );
      }
      return;
    }
    case 'tombstone_create': {
      if (!event.nameHmac) return;
      statements.push(
        stmt(
          `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
           VALUES (?, ?, 'delete', ?, ?)
           ON CONFLICT(name_hmac) DO UPDATE SET purge_after = MAX(deleted_callsigns.purge_after, excluded.purge_after)`,
          event.nameHmac,
          runtime.config.tombstoneKeyVersion,
          event.ts,
          event.ts + TOMBSTONE_RETENTION_MS,
        ),
      );
      return;
    }
    case 'tombstone_remove': {
      if (!options.committed || !event.nameHmac) return;
      statements.push(
        stmt(
          'DELETE FROM deleted_callsigns WHERE name_hmac = ?',
          event.nameHmac,
        ),
      );
      return;
    }
    case 'eligibility_revoke': {
      statements.push(
        stmt(
          'UPDATE runs SET leaderboard_eligible = 0 WHERE id = ?',
          event.entityId,
        ),
      );
      return;
    }
    case 'claim_release': {
      const version = event.version ?? 0;
      if (event.playerId) {
        statements.push(
          stmt(
            `UPDATE players SET station_callsign = NULL, name_norm = NULL, station_continent = NULL,
               callsign_verified = 0, binding_version = MAX(binding_version, ?)
             WHERE id = ? AND binding_version < ?`,
            version,
            event.playerId,
            version,
          ),
        );
      }
      return;
    }
    case 'claim_grant': {
      const version = event.version ?? 0;
      if (event.playerId) {
        statements.push(
          stmt(
            `UPDATE players SET binding_version = MAX(binding_version, ?)
             WHERE id = ? AND binding_version < ?`,
            version,
            event.playerId,
            version,
          ),
        );
        unresolved.push(`claim_binding_requires_manual:${event.eventId}`);
      }
      return;
    }
    case 'unfreeze':
    case 'flags': {
      // Recovery always keeps read-only until a fresh dual-approved unfreeze.
      return;
    }
    default:
      return;
  }
}

async function applySettlementEvents(
  runtime: AppRuntime,
  events: Awaited<ReturnType<AppRuntime['external']['settlementLog']['list']>>,
  unresolved: string[],
): Promise<number> {
  let replayed = 0;
  const now = runtime.now;
  for (const event of events) {
    const summary = await decryptOutboxSummary(
      runtime,
      event.eventId,
      event.encryptedSummary,
    );
    if (!summary) {
      unresolved.push(`settlement_decrypt_failed:${event.eventId}`);
      continue;
    }
    const digest = await digestSummary(runtime, summary);
    if (digest !== event.digest) {
      unresolved.push(`settlement_digest_conflict:${event.eventId}`);
      continue;
    }
    const eventType = String(summary.eventType ?? '');
    const runId = String(summary.runId ?? '');
    const ticketId = String(summary.ticketId ?? '');
    if (!runId || !ticketId) {
      unresolved.push(`settlement_missing_ids:${event.eventId}`);
      continue;
    }
    const existingRun = await dbFirst<RunRow>(
      runtime.db,
      'SELECT * FROM runs WHERE id = ?',
      runId,
    );
    if (eventType === 'accepted' || eventType === 'semantic_rejected') {
      const payloadSha = String(summary.payloadSha256 ?? '');
      if (existingRun) {
        if (existingRun.payload_sha256 !== payloadSha) {
          unresolved.push(`settlement_run_conflict:${runId}`);
          continue;
        }
      } else {
        const playerId = String(summary.playerId ?? '');
        const player = await dbFirst<PlayerRow>(
          runtime.db,
          'SELECT * FROM players WHERE id = ?',
          playerId,
        );
        if (!player) {
          unresolved.push(`settlement_player_missing:${runId}`);
          continue;
        }
        const isAccepted = eventType === 'accepted';
        const row: Record<string, unknown> = {
          id: runId,
          player_id: playerId,
          ticket_id: ticketId,
          contest_id: summary.contestId ?? '',
          mode_id: summary.modeId ?? '',
          difficulty_id: summary.difficultyId ?? '',
          duration_seconds: summary.durationSeconds ?? 0,
          station_callsign: summary.stationCallsign ?? '',
          station_continent: summary.stationContinent ?? '',
          accent_id: summary.accentId ?? 'auto',
          binding_version: summary.bindingVersion ?? 0,
          leaderboard_eligible: summary.leaderboardEligible ?? 1,
          initial_status:
            summary.initialStatus ?? (isAccepted ? 'verified' : 'rejected'),
          status: summary.status ?? (isAccepted ? 'verified' : 'rejected'),
          review_reason: summary.reviewReason ?? null,
          visibility: summary.visibility ?? 'public',
          finished_at_ms: summary.finishedAtMs ?? null,
          verified_score: isAccepted ? (summary.verifiedScore ?? null) : null,
          verified_qso_count: isAccepted
            ? (summary.verifiedQsoCount ?? null)
            : null,
          raw_score: summary.rawScore ?? null,
          normalized_score: isAccepted
            ? (summary.normalizedScore ?? null)
            : null,
          served_count: summary.servedCount ?? null,
          answer_count: summary.answerCount ?? null,
          pack_hash: summary.packHash ?? '',
          pack_object_key: summary.packObjectKey ?? null,
          pack_length: summary.packLength ?? 0,
          max_score: summary.maxScore ?? 0,
          content_version: summary.contentVersion ?? '',
          ruleset_version: summary.rulesetVersion ?? 0,
          generator_version: summary.generatorVersion ?? 0,
          seed_pool_version: summary.seedPoolVersion ?? 0,
          manifest_version: summary.manifestVersion ?? 0,
          board_key: summary.boardKey ?? '',
          reject_reason: summary.rejectReason ?? null,
          risk_score: summary.riskScore ?? null,
          risk_flags: summary.riskFlags ?? null,
          evidence_json: summary.evidenceJson ?? null,
          quarantined_at:
            summary.quarantinedAt ??
            (summary.initialStatus === 'quarantined'
              ? (summary.submittedAt ?? now)
              : null),
          consent_version: summary.consentVersion ?? null,
          started_at: summary.startedAt ?? null,
          ended_at: summary.endedAt ?? null,
          submitted_at: summary.submittedAt ?? now,
          payload_sha256: payloadSha,
          detail_key: summary.detailKey ?? null,
          detail_expires_at: summary.detailExpiresAt ?? null,
        };
        try {
          await dbBatch(runtime.db, [
            buildRunInsert(row, 'EXISTS (SELECT 1 FROM players WHERE id = ?)', [
              playerId,
            ]),
          ]);
        } catch {
          unresolved.push(`settlement_run_insert_failed:${runId}`);
          continue;
        }
      }
      const reason =
        eventType === 'semantic_rejected' ? 'rejected' : 'submitted';
      await dbRun(
        runtime.db,
        `UPDATE tickets SET status = 'consumed', consumed_reason = ?, consumed_at = COALESCE(consumed_at, ?)
         WHERE id = ? AND (status IN ('open', 'frozen') OR (status = 'consumed' AND consumed_reason = ?))`,
        reason,
        summary.submittedAt ?? now,
        ticketId,
        reason,
      );
    } else if (eventType === 'malformed_rejected') {
      try {
        await dbBatch(runtime.db, [
          stmt(
            `INSERT INTO submission_rejections (run_id, ticket_id, reason, attempts, created_at)
             VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(run_id) DO NOTHING`,
            runId,
            ticketId,
            summary.reason ?? 'malformed_attempts_exceeded',
            summary.attempts ?? runtime.config.malformedAttemptLimit,
            summary.createdAt ?? now,
          ),
        ]);
      } catch {
        // ticket_id unique conflict may mean duplicate event under another run_id
      }
      await dbRun(
        runtime.db,
        `UPDATE tickets SET status = 'consumed', consumed_reason = 'rejected', consumed_at = COALESCE(consumed_at, ?)
         WHERE id = ? AND (status IN ('open', 'frozen') OR (status = 'consumed' AND consumed_reason = 'rejected'))`,
        summary.createdAt ?? now,
        ticketId,
      );
    } else if (eventType === 'abandoned') {
      await dbRun(
        runtime.db,
        `UPDATE tickets SET status = 'consumed', consumed_reason = 'abandoned', consumed_at = COALESCE(consumed_at, ?)
         WHERE id = ? AND (status IN ('open', 'frozen') OR (status = 'consumed' AND consumed_reason = 'abandoned'))`,
        summary.consumedAt ?? now,
        ticketId,
      );
    } else {
      unresolved.push(`settlement_unknown_type:${event.eventId}`);
      continue;
    }
    try {
      await dbRun(
        runtime.db,
        `INSERT INTO settlement_outbox
           (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(run_id) DO UPDATE SET confirmed_at = COALESCE(settlement_outbox.confirmed_at, excluded.confirmed_at)`,
        runId,
        ticketId,
        event.eventId,
        event.digest,
        event.encryptedSummary,
        eventType,
        event.ts,
        now,
      );
    } catch {
      unresolved.push(`settlement_outbox_conflict:${runId}`);
      continue;
    }
    replayed += 1;
  }
  return replayed;
}

async function verifyManifestsAndPacks(
  runtime: AppRuntime,
  unresolved: string[],
): Promise<void> {
  const config = runtime.config;
  for (const entry of config.trust.versions.values()) {
    if (!entry.acceptExisting) continue;
    const doc = await loadManifestDocument(
      runtime.trustRuntime,
      config,
      entry.manifestVersion,
      entry.manifestVersion >= config.minManifestVersion
        ? 'existing'
        : 'existing',
      runtime.now,
    );
    if (!doc.ok) {
      unresolved.push(
        `manifest_unverified:v${entry.manifestVersion}:${doc.code}:${doc.reason}`,
      );
      continue;
    }
    for (const manifestEntry of doc.manifest.entries) {
      let object: Awaited<ReturnType<AppRuntime['packs']['get']>>;
      try {
        object = await runtime.packs.get(manifestEntry.objectKey);
      } catch {
        unresolved.push(`pack_read_error:${manifestEntry.packHash}`);
        continue;
      }
      if (!object) {
        unresolved.push(`pack_missing:${manifestEntry.packHash}`);
        continue;
      }
      const bytes = new Uint8Array(await object.arrayBuffer());
      const digest = await sha256Hex(bytes);
      if (manifestEntry.objectKey !== `packs/sha256/${digest}`) {
        unresolved.push(`pack_object_hash:${manifestEntry.packHash}`);
        continue;
      }
      const decoded = decodePackBytes(bytes);
      if (!decoded.ok) {
        unresolved.push(`pack_decode:${manifestEntry.packHash}`);
        continue;
      }
      const canonical = await packHashOf(decoded.pack);
      if (canonical !== manifestEntry.packHash) {
        unresolved.push(`pack_hash:${manifestEntry.packHash}`);
        continue;
      }
      if (
        decoded.pack.packLength !== manifestEntry.length ||
        decoded.pack.maxScore !== manifestEntry.maxScore ||
        decoded.pack.stationContinent !== manifestEntry.stationContinent ||
        decoded.pack.variantNonce !== manifestEntry.variantNonce
      ) {
        unresolved.push(`pack_metadata:${manifestEntry.packHash}`);
      }
    }
  }
}

export async function reconcileAfterRestore(
  runtime: AppRuntime,
): Promise<ReconcileReport> {
  const config = runtime.config;
  const now = runtime.now;
  const flags = await loadEffectiveFlags(runtime.db, config);
  if (!flags.readonly) {
    throw new ProblemError(409, 'conflict', {
      detail: 'readonly freeze required before reconcile',
    });
  }
  const report: ReconcileReport = {
    issuedPacksBlocked: 0,
    attemptsRestored: 0,
    quotaHighWater: 0,
    budgetHighWater: 0,
    frozenTickets: 0,
    replayedOutcomes: 0,
    unresolved: [],
    boardsRebuilt: 0,
  };

  // 1. Issue ledger rebuild.
  let ledgerEvents: Awaited<
    ReturnType<AppRuntime['external']['issueLedger']['list']>
  > | null = null;
  try {
    ledgerEvents = await runtime.external.issueLedger.list();
  } catch {
    report.unresolved.push('issue_ledger_unavailable');
  }
  if (ledgerEvents) {
    const players = await dbAll<{ id: string }>(
      runtime.db,
      'SELECT id FROM players',
    );
    const refMap = new Map<string, string>();
    for (const row of players) {
      refMap.set(await playerRefHmac(config, row.id), row.id);
    }
    const packHashes = new Set<string>();
    const attempts = new Map<
      string,
      { playerId: string; event: (typeof ledgerEvents)[number] }
    >();
    const quotaCounts = new Map<
      string,
      { playerId: string; day: string; count: number }
    >();
    const globalCounts = new Map<string, number>();
    const partitionCounts = new Map<
      string,
      { day: string; partition: string; count: number }
    >();
    for (const event of ledgerEvents) {
      packHashes.add(event.packHash);
      const playerId = refMap.get(event.playerRef);
      if (playerId) {
        attempts.set(`${playerId}|${event.issueAttemptId}`, {
          playerId,
          event,
        });
        const qKey = `${playerId}|${event.quotaDay}`;
        const q = quotaCounts.get(qKey) ?? {
          playerId,
          day: event.quotaDay,
          count: 0,
        };
        q.count += 1;
        quotaCounts.set(qKey, q);
      }
      globalCounts.set(
        event.quotaDay,
        (globalCounts.get(event.quotaDay) ?? 0) + 1,
      );
      const pKey = `${event.quotaDay}|${event.partition}`;
      const p = partitionCounts.get(pKey) ?? {
        day: event.quotaDay,
        partition: event.partition,
        count: 0,
      };
      p.count += 1;
      partitionCounts.set(pKey, p);
    }
    const statements: SqlStatement[] = [];
    for (const packHash of packHashes) {
      const event = ledgerEvents.find((e) => e.packHash === packHash);
      statements.push(
        stmt(
          `INSERT INTO ledger_issued_packs (pack_hash, ticket_id, restored_from_ledger, updated_at)
           VALUES (?, ?, 1, ?)
           ON CONFLICT(pack_hash) DO UPDATE SET restored_from_ledger = 1, updated_at = excluded.updated_at`,
          packHash,
          event?.ticketId ?? '',
          now,
        ),
        stmt(
          `UPDATE seed_pool SET status = 'issued', issued_at = COALESCE(issued_at, ?)
           WHERE pack_hash = ? AND status = 'available'`,
          event?.reservedAt ?? now,
          packHash,
        ),
      );
    }
    for (const { playerId, event } of attempts.values()) {
      statements.push(
        stmt(
          `INSERT INTO ledger_issued_attempts (player_id, issue_attempt_id, ticket_id, pack_hash)
           VALUES (?, ?, ?, ?)
           ON CONFLICT(player_id, issue_attempt_id) DO NOTHING`,
          playerId,
          event.issueAttemptId,
          event.ticketId,
          event.packHash,
        ),
      );
    }
    for (const q of quotaCounts.values()) {
      statements.push(
        stmt(
          `INSERT INTO player_quota_high_water (player_id, utc_day, count, updated_at)
           VALUES (?, ?, ?, ?)
           ON CONFLICT(player_id, utc_day) DO UPDATE SET count = MAX(player_quota_high_water.count, excluded.count), updated_at = excluded.updated_at`,
          q.playerId,
          q.day,
          q.count,
          now,
        ),
      );
      report.quotaHighWater += 1;
    }
    for (const [day, count] of globalCounts.entries()) {
      statements.push(
        stmt(
          `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
           VALUES (?, 'issue', 'global', ?, ?)
           ON CONFLICT(utc_day, scope, partition) DO UPDATE SET count = MAX(daily_budget_high_water.count, excluded.count), updated_at = excluded.updated_at`,
          day,
          count,
          now,
        ),
      );
      report.budgetHighWater += 1;
    }
    for (const p of partitionCounts.values()) {
      statements.push(
        stmt(
          `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
           VALUES (?, 'issue', ?, ?, ?)
           ON CONFLICT(utc_day, scope, partition) DO UPDATE SET count = MAX(daily_budget_high_water.count, excluded.count), updated_at = excluded.updated_at`,
          p.day,
          p.partition,
          p.count,
          now,
        ),
      );
      report.budgetHighWater += 1;
    }
    for (let i = 0; i < statements.length; i += 80) {
      await dbBatch(runtime.db, statements.slice(i, i + 80));
    }
    report.issuedPacksBlocked = packHashes.size;
    report.attemptsRestored = attempts.size;
  }

  // 2. Security/lifecycle log replay (before settlement so deletion/tightening wins).
  try {
    const securityEvents = await runtime.external.securityLog.list();
    await applySecurityEvents(runtime, securityEvents, report.unresolved);
  } catch {
    report.unresolved.push('security_log_unavailable');
  }

  // 3. Freeze all open/unconfirmed tickets from the snapshot.
  const freezeResult = await dbRun(
    runtime.db,
    `UPDATE tickets SET status = 'frozen' WHERE status = 'open'`,
  );
  report.frozenTickets = changesOf(freezeResult);

  // 4. Settlement log replay (idempotent, no re-scoring, no new auth).
  try {
    const settlementEvents = await runtime.external.settlementLog.list();
    report.replayedOutcomes = await applySettlementEvents(
      runtime,
      settlementEvents,
      report.unresolved,
    );
  } catch {
    report.unresolved.push('settlement_log_unavailable');
  }

  // 5. Trust config / manifests / pack hashes verification.
  try {
    await verifyManifestsAndPacks(runtime, report.unresolved);
  } catch {
    report.unresolved.push('trust_verification_error');
  }

  // 6. Recompute materialized boards + cache epoch.
  try {
    const rebuild = await rebuildAllBoards(runtime.db, now, { wipe: true });
    report.boardsRebuilt = rebuild.rowsAfter;
    await dbBatch(runtime.db, [bumpCacheEpochStatement(now)]);
  } catch {
    report.unresolved.push('board_rebuild_failed');
  }

  // 7. Sanitized audit record (no PII/secrets).
  await dbBatch(runtime.db, [
    auditInsertStatement(now, {
      actor: 'system',
      action: 'reconcile_after_restore',
      target: 'environment',
      after: {
        issuedPacksBlocked: report.issuedPacksBlocked,
        attemptsRestored: report.attemptsRestored,
        quotaHighWater: report.quotaHighWater,
        budgetHighWater: report.budgetHighWater,
        frozenTickets: report.frozenTickets,
        replayedOutcomes: report.replayedOutcomes,
        boardsRebuilt: report.boardsRebuilt,
        unresolved: report.unresolved.length,
      },
      reason: 'snapshot_restore',
      requestId: randomId('rec_'),
    }),
  ]);
  return report;
}
