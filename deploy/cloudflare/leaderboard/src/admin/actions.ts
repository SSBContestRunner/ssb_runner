// Admin actions (all dual-approved via approvals in production; directly callable in
// tests). Every action writes admin_audit and, where public visibility/eligibility
// changes, the external security log and cache epoch.

import {
  changesOf,
  dbAll,
  dbBatch,
  dbFirst,
  dbRun,
  isUniqueConstraintError,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import { auditInsertStatement, writeAudit } from '../domain/audit.ts';
import { resolveContinent } from '../domain/continent.ts';
import { setRuntimeFlag } from '../domain/flags.ts';
import type { ClaimRow, PlayerRow, RunRow } from '../domain/models.ts';
import { runWithSecurityLog } from '../domain/securityLog.ts';
import { ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import {
  bumpCacheEpochStatement,
  computePlayerRecomputeStatements,
  recomputeForEndedAt,
  reconcileBoards,
} from '../leaderboard/recompute.ts';
import {
  callsignTombstoneHmac,
  tombstoneDeleteStatement,
  tombstoneInsertStatement,
} from '../lifecycle/callsign.ts';
import { changeRunVisibility } from '../lifecycle/privacy.ts';
import { runPurge } from '../lifecycle/purge.ts';
import { dayKey } from '../protocol/board.ts';
import { HEX64_RE } from '../protocol/constants.ts';
import {
  generateRecoveryCode,
  generateToken,
  randomHex,
  randomId,
  sha256Hex,
} from '../protocol/crypto.ts';
import { loadManifestDocument } from '../trust/manifest.ts';

export interface AdminActionContext {
  actor: string;
  proposer?: string;
  requestId?: string;
  reason?: string;
  target?: string;
  params: Record<string, unknown>;
}

export const ADMIN_ACTIONS = [
  'review',
  'ban',
  'unban',
  'hide',
  'unhide',
  'revoke_pack',
  'reset_recovery',
  'claim_decision',
  'rebind_manifest',
  'reconcile',
  'purge',
  'flags',
  'unfreeze',
  'close_unresolved',
] as const;

export type AdminActionName = (typeof ADMIN_ACTIONS)[number];

function requireString(
  params: Record<string, unknown>,
  key: string,
  fallback?: string,
): string {
  const value = params[key] ?? fallback;
  if (typeof value !== 'string' || value.length === 0 || value.length > 256) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: `${key} invalid`,
    });
  }
  return value;
}

function optionalString(value: unknown, maxLength = 512): string | null {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string' || value.length > maxLength) {
    throw new ProblemError(400, 'malformed_payload');
  }
  return value;
}

function requireInt(params: Record<string, unknown>, key: string): number {
  const value = params[key];
  if (typeof value !== 'number' || !Number.isSafeInteger(value)) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: `${key} invalid`,
    });
  }
  return value;
}

export async function actionReview(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const runId = requireString(ctx.params, 'runId', ctx.target);
  const decision = requireString(ctx.params, 'decision');
  if (
    decision !== 'approve' &&
    decision !== 'reject' &&
    decision !== 'keep' &&
    decision !== 'close_unresolved'
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'decision invalid',
    });
  }
  const note = optionalString(ctx.params.note);
  const now = runtime.now;
  const run = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ?',
    runId,
  );
  if (!run) throw new ProblemError(404, 'not_found');
  if (run.status !== 'quarantined') {
    throw new ProblemError(409, 'conflict', {
      detail: 'run not quarantined',
    });
  }
  const statements: SqlStatement[] = [];
  let newStatus = run.status;
  if (decision === 'approve') {
    newStatus = 'verified';
    statements.push(
      stmt(
        `UPDATE runs SET status = 'verified', review_action = 'approve', review_reason = NULL,
           reviewed_by = ?, reviewed_at = ?, review_note = ?
         WHERE id = ? AND status = 'quarantined'`,
        ctx.actor,
        now,
        note,
        run.id,
      ),
    );
  } else if (decision === 'reject') {
    newStatus = 'rejected';
    statements.push(
      stmt(
        `UPDATE runs SET status = 'rejected', review_action = 'reject', review_reason = ?,
           reviewed_by = ?, reviewed_at = ?, review_note = ?
         WHERE id = ? AND status = 'quarantined'`,
        note ?? 'review_rejected',
        ctx.actor,
        now,
        note,
        run.id,
      ),
    );
  } else if (decision === 'keep') {
    statements.push(
      stmt(
        `UPDATE runs SET review_action = 'keep', reviewed_by = ?, reviewed_at = ?, review_note = ?
         WHERE id = ? AND status = 'quarantined'`,
        ctx.actor,
        now,
        note,
        run.id,
      ),
    );
  } else {
    statements.push(
      stmt(
        `UPDATE runs SET review_action = 'close_unresolved', reviewed_by = ?, reviewed_at = ?, review_note = ?
         WHERE id = ? AND status = 'quarantined'`,
        ctx.actor,
        now,
        note ?? 'closed_unresolved',
        run.id,
      ),
    );
  }
  if (
    (decision === 'approve' || decision === 'reject') &&
    run.ended_at !== null
  ) {
    statements.push(
      ...recomputeForEndedAt(run.player_id, run.board_key, run.ended_at, now),
    );
    statements.push(
      bumpCacheEpochStatement(now, {
        sql: 'EXISTS (SELECT 1 FROM runs WHERE id = ? AND status = ?)',
        params: [run.id, newStatus],
      }),
    );
  }
  // Audit only when this request actually performed the conditional transition.
  statements.push(
    stmt(
      `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
       SELECT ?, ?, 'review', ?, ?, ?, ?, ?, ?
       WHERE EXISTS (
         SELECT 1 FROM runs WHERE id = ? AND review_action = ? AND reviewed_by = ? AND reviewed_at = ?
       )`,
      randomId('aud_'),
      ctx.actor,
      run.id,
      JSON.stringify({ status: run.status }),
      JSON.stringify({ status: newStatus, reviewAction: decision }),
      note ?? ctx.reason ?? null,
      ctx.requestId ?? null,
      now,
      run.id,
      decision,
      ctx.actor,
      now,
    ),
  );
  await runWithSecurityLog(
    runtime,
    {
      type: 'review',
      playerId: run.player_id,
      entityId: run.id,
      state: newStatus,
      reason: decision,
    },
    async () => {
      const results = await dbBatch(runtime.db, statements);
      if (changesOf(results[0]) !== 1) {
        const refreshed = await dbFirst<RunRow>(
          runtime.db,
          'SELECT * FROM runs WHERE id = ?',
          run.id,
        );
        if (refreshed && refreshed.status !== 'quarantined') {
          throw new ProblemError(409, 'conflict');
        }
        throw new ProblemError(503, 'not_committed');
      }
      return true;
    },
  );
  return { runId: run.id, status: newStatus, reviewAction: decision };
}

export async function actionBanUnban(
  runtime: AppRuntime,
  ctx: AdminActionContext,
  ban: boolean,
): Promise<Record<string, unknown>> {
  const playerId = requireString(ctx.params, 'playerId', ctx.target);
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    playerId,
  );
  if (!player) throw new ProblemError(404, 'not_found');
  const targetStatus = ban ? 'banned' : 'active';
  if (player.status === targetStatus) {
    return { playerId, status: targetStatus, changed: false };
  }
  if (player.status === 'pending_deletion') {
    throw new ProblemError(409, 'conflict', {
      detail: 'player pending deletion',
    });
  }
  const now = runtime.now;
  const recompute = await computePlayerRecomputeStatements(
    runtime.db,
    playerId,
    now,
  );
  const statements: SqlStatement[] = [
    stmt(
      `UPDATE players SET status = ? WHERE id = ? AND status = ?`,
      targetStatus,
      playerId,
      ban ? 'active' : 'banned',
    ),
    ...recompute,
    bumpCacheEpochStatement(now, {
      sql: 'EXISTS (SELECT 1 FROM players WHERE id = ? AND status = ?)',
      params: [playerId, targetStatus],
    }),
    auditInsertStatement(now, {
      actor: ctx.actor,
      action: ban ? 'ban' : 'unban',
      target: playerId,
      before: { status: player.status },
      after: { status: targetStatus },
      reason: ctx.reason ?? null,
      requestId: ctx.requestId ?? null,
    }),
  ];
  await runWithSecurityLog(
    runtime,
    {
      type: ban ? 'ban' : 'unban',
      playerId,
      state: targetStatus,
      reason: ctx.reason,
    },
    async () => {
      const results = await dbBatch(runtime.db, statements);
      if (changesOf(results[0]) !== 1) {
        const refreshed = await dbFirst<PlayerRow>(
          runtime.db,
          'SELECT * FROM players WHERE id = ?',
          playerId,
        );
        if (refreshed?.status === targetStatus) return true;
        throw new ProblemError(409, 'conflict');
      }
      return true;
    },
  );
  return { playerId, status: targetStatus, changed: true };
}

export async function actionHideUnhide(
  runtime: AppRuntime,
  ctx: AdminActionContext,
  hide: boolean,
): Promise<Record<string, unknown>> {
  const runId = requireString(ctx.params, 'runId', ctx.target);
  const result = await changeRunVisibility(runtime, {
    runId,
    visibility: hide ? 'hidden' : 'public',
    hiddenBy: hide ? 'admin' : null,
    actor: ctx.actor,
    action: hide ? 'admin_hide' : 'admin_unhide',
    reason: ctx.reason ?? ctx.params.reason?.toString() ?? 'admin',
    requestId: ctx.requestId,
  });
  return {
    runId: result.run.id,
    visibility: result.run.visibility,
    changed: result.changed,
  };
}

export async function actionResetRecovery(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const playerId = requireString(ctx.params, 'playerId', ctx.target);
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    playerId,
  );
  if (!player) throw new ProblemError(404, 'not_found');
  const recoveryCode = generateRecoveryCode();
  const recoveryHash = await sha256Hex(recoveryCode);
  const randomTokenHash = await sha256Hex(
    `reset:${generateToken()}:${randomHex(16)}`,
  );
  const now = runtime.now;
  const newVersion = player.token_version + 1;
  await runWithSecurityLog(
    runtime,
    {
      type: 'reset_recovery',
      playerId,
      version: newVersion,
      state: 'reset',
      reason: ctx.reason,
    },
    async () => {
      const results = await dbBatch(runtime.db, [
        stmt(
          `UPDATE players SET recovery_hash = ?, token_hash = ?, token_expires_at = 0,
             token_version = token_version + 1, last_seen_at = ?
           WHERE id = ? AND token_version = ?`,
          recoveryHash,
          randomTokenHash,
          now,
          playerId,
          player.token_version,
        ),
        auditInsertStatement(now, {
          actor: ctx.actor,
          action: 'reset_recovery',
          target: playerId,
          before: { tokenVersion: player.token_version },
          after: { tokenVersion: newVersion },
          reason: ctx.reason ?? null,
          requestId: ctx.requestId ?? null,
        }),
      ]);
      if (changesOf(results[0]) !== 1) {
        throw new ProblemError(409, 'conflict');
      }
      return true;
    },
    { credential: true },
  );
  return { playerId, recoveryCode };
}

export async function actionRevokePack(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const packHash = requireString(ctx.params, 'packHash', ctx.target);
  if (!HEX64_RE.test(packHash)) {
    throw new ProblemError(400, 'malformed_payload');
  }
  const now = runtime.now;
  const row = await dbFirst<{ status: string }>(
    runtime.db,
    'SELECT status FROM seed_pool WHERE pack_hash = ?',
    packHash,
  );
  if (!row) throw new ProblemError(404, 'not_found');
  if (row.status === 'revoked') {
    return { packHash, status: 'revoked', changed: false };
  }
  if (row.status !== 'available') {
    throw new ProblemError(409, 'conflict', {
      detail: 'only available packs can be revoked',
    });
  }
  const results = await dbBatch(runtime.db, [
    stmt(
      `UPDATE seed_pool SET status = 'revoked' WHERE pack_hash = ? AND status = 'available'`,
      packHash,
    ),
    auditInsertStatement(now, {
      actor: ctx.actor,
      action: 'revoke_pack',
      target: packHash,
      before: { status: 'available' },
      after: { status: 'revoked' },
      reason: ctx.reason ?? null,
      requestId: ctx.requestId ?? null,
    }),
  ]);
  if (changesOf(results[0]) !== 1) {
    throw new ProblemError(409, 'conflict');
  }
  return { packHash, status: 'revoked', changed: true };
}

export async function actionRebindManifest(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const fromVersion = requireInt(ctx.params, 'fromVersion');
  const toVersion = requireInt(ctx.params, 'toVersion');
  if (fromVersion === toVersion) {
    throw new ProblemError(400, 'malformed_payload');
  }
  const now = runtime.now;
  const fromDoc = await loadManifestDocument(
    runtime.trustRuntime,
    runtime.config,
    fromVersion,
    'existing',
    now,
  );
  if (!fromDoc.ok) {
    throw new ProblemError(
      503,
      fromDoc.code === 'manifest_untrusted'
        ? 'manifest_untrusted'
        : 'not_committed',
    );
  }
  const toDoc = await loadManifestDocument(
    runtime.trustRuntime,
    runtime.config,
    toVersion,
    'new',
    now,
  );
  if (!toDoc.ok) {
    throw new ProblemError(
      503,
      toDoc.code === 'manifest_untrusted'
        ? 'manifest_untrusted'
        : 'not_committed',
    );
  }
  const availableRows = await dbAll<{
    pack_hash: string;
    pack_object_key: string;
    pack_length: number;
    max_score: number;
    station_continent: string;
    variant_nonce: string;
  }>(
    runtime.db,
    `SELECT pack_hash, pack_object_key, pack_length, max_score, station_continent, variant_nonce
     FROM seed_pool WHERE status = 'available' AND manifest_version = ?`,
    fromVersion,
  );
  const toEntries = new Map(
    toDoc.manifest.entries.map((entry) => [entry.packHash, entry]),
  );
  const uncovered: string[] = [];
  for (const row of availableRows) {
    const entry = toEntries.get(row.pack_hash);
    if (
      !entry ||
      entry.objectKey !== row.pack_object_key ||
      entry.length !== row.pack_length ||
      entry.maxScore !== row.max_score ||
      entry.stationContinent !== row.station_continent ||
      entry.variantNonce !== row.variant_nonce
    ) {
      uncovered.push(row.pack_hash);
    }
  }
  if (uncovered.length > 0) {
    await writeAudit(runtime.db, now, {
      actor: ctx.actor,
      action: 'rebind_manifest_failed',
      target: `${fromVersion}->${toVersion}`,
      after: { uncovered: uncovered.length },
      reason: ctx.reason ?? 'uncoverable rows',
      requestId: ctx.requestId ?? null,
    });
    throw new ProblemError(409, 'conflict', {
      detail: 'new manifest does not cover all available entries',
      extra: { uncovered: uncovered.length },
    });
  }
  const results = await dbBatch(runtime.db, [
    stmt(
      `UPDATE seed_pool SET manifest_version = ?
       WHERE status = 'available' AND manifest_version = ?`,
      toVersion,
      fromVersion,
    ),
    auditInsertStatement(now, {
      actor: ctx.actor,
      action: 'rebind_manifest',
      target: `${fromVersion}->${toVersion}`,
      before: { fromVersion, available: availableRows.length },
      after: { toVersion, available: availableRows.length },
      reason: ctx.reason ?? null,
      requestId: ctx.requestId ?? null,
    }),
  ]);
  void fromDoc;
  return {
    fromVersion,
    toVersion,
    rebound: changesOf(results[0]),
  };
}

const FLAG_KEYS_MAP: Record<string, string> = {
  readonlyMode: 'readonly_mode',
  readonly_mode: 'readonly_mode',
  enableRegistration: 'enable_registration',
  enable_registration: 'enable_registration',
  enableIssue: 'enable_issue',
  enable_issue: 'enable_issue',
  enableSubmit: 'enable_submit',
  enable_submit: 'enable_submit',
  enablePublicLeaderboard: 'enable_public_leaderboard',
  enable_public_leaderboard: 'enable_public_leaderboard',
  incidentStopSubmit: 'incident_stop_submit',
  incident_stop_submit: 'incident_stop_submit',
};

export async function actionFlags(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const raw =
    ctx.params.flags && typeof ctx.params.flags === 'object'
      ? (ctx.params.flags as Record<string, unknown>)
      : ctx.params;
  const entries: Array<[string, boolean]> = [];
  for (const [key, value] of Object.entries(raw)) {
    if (key === 'flags') continue;
    const mapped = FLAG_KEYS_MAP[key];
    if (!mapped) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: `unknown flag ${key}`,
      });
    }
    if (typeof value !== 'boolean') {
      throw new ProblemError(400, 'malformed_payload', {
        detail: `flag ${key} must be boolean`,
      });
    }
    entries.push([mapped, value]);
  }
  if (entries.length === 0) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'no flags provided',
    });
  }
  const now = runtime.now;
  const before: Record<string, string> = {};
  const existing = await dbAll<{ key: string; value: string }>(
    runtime.db,
    'SELECT key, value FROM runtime_flags',
  );
  for (const row of existing) before[row.key] = row.value;
  const statements: SqlStatement[] = [];
  const applied: Record<string, boolean> = {};
  for (const [key, value] of entries) {
    statements.push(
      stmt(
        `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
        key,
        value ? 'true' : 'false',
        now,
        ctx.actor,
      ),
    );
    applied[key] = value;
  }
  statements.push(bumpCacheEpochStatement(now));
  statements.push(
    auditInsertStatement(now, {
      actor: ctx.actor,
      action: 'flags',
      target: 'runtime_flags',
      before,
      after: applied,
      reason: ctx.reason ?? null,
      requestId: ctx.requestId ?? null,
    }),
  );
  await dbBatch(runtime.db, statements);
  return { flags: applied };
}

export async function actionReconcile(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const report = await reconcileBoards(runtime.db, runtime.now);
  await writeAudit(runtime.db, runtime.now, {
    actor: ctx.actor,
    action: 'reconcile',
    target: 'player_board_scores',
    after: {
      diffs: report.diffs.length,
      rowsBefore: report.rowsBefore,
      rowsAfter: report.rowsAfter,
    },
    reason: ctx.reason ?? null,
    requestId: ctx.requestId ?? null,
  });
  return {
    diffs: report.diffs.slice(0, 50),
    diffCount: report.diffs.length,
    rowsBefore: report.rowsBefore,
    rowsAfter: report.rowsAfter,
  };
}

export async function actionPurge(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const report = await runPurge(runtime);
  return { ...report, actor: ctx.actor };
}

export async function actionUnfreeze(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const now = runtime.now;
  const statements: SqlStatement[] = [
    stmt(
      `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
       VALUES ('readonly_mode', 'false', ?, ?)
       ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
      now,
      ctx.actor,
    ),
    stmt(
      `INSERT INTO runtime_flags (key, value, updated_at, updated_by)
       VALUES ('incident_stop_submit', 'false', ?, ?)
       ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
      now,
      ctx.actor,
    ),
    bumpCacheEpochStatement(now),
    auditInsertStatement(now, {
      actor: ctx.actor,
      action: 'unfreeze',
      target: 'runtime_flags',
      before: { readonly_mode: 'true' },
      after: { readonly_mode: 'false', incident_stop_submit: 'false' },
      reason: ctx.reason ?? 'reconcile_complete',
      requestId: ctx.requestId ?? null,
    }),
  ];
  await runWithSecurityLog(
    runtime,
    {
      type: 'unfreeze',
      state: 'active',
      reason: ctx.reason,
    },
    async () => {
      await dbBatch(runtime.db, statements);
      return true;
    },
  );
  return { readonly: false, incidentStopSubmit: false };
}

async function actionClaimDecision(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const claimId = requireString(ctx.params, 'claimId', ctx.target);
  const decision = requireString(ctx.params, 'decision');
  if (decision !== 'approve' && decision !== 'reject') {
    throw new ProblemError(400, 'malformed_payload');
  }
  const note = optionalString(ctx.params.note);
  const claim = await dbFirst<ClaimRow>(
    runtime.db,
    'SELECT * FROM callsign_claims WHERE id = ?',
    claimId,
  );
  if (!claim) throw new ProblemError(404, 'not_found');
  if (claim.status !== 'pending') {
    throw new ProblemError(409, 'claim_conflict');
  }
  const now = runtime.now;
  if (decision === 'reject') {
    const statements: SqlStatement[] = [
      stmt(
        `UPDATE callsign_claims SET status = 'rejected', approver = ?, decided_at = ?,
           updated_at = ?, decision_note = ?
         WHERE id = ? AND status = 'pending'`,
        ctx.actor,
        now,
        now,
        note,
        claimId,
      ),
      auditInsertStatement(now, {
        actor: ctx.actor,
        action: 'claim_reject',
        target: claimId,
        before: { status: 'pending' },
        after: { status: 'rejected' },
        reason: note ?? ctx.reason ?? null,
        requestId: ctx.requestId ?? null,
      }),
    ];
    await dbBatch(runtime.db, statements);
    return { claimId, status: 'rejected' };
  }

  const claimant = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    claim.claimant_player_id,
  );
  if (!claimant) throw new ProblemError(409, 'claim_conflict');
  if (claimant.status !== 'active') {
    throw new ProblemError(409, 'claim_conflict', {
      detail: 'claimant not active',
    });
  }
  if (claimant.binding_version !== claim.claimant_binding_version) {
    throw new ProblemError(409, 'claim_conflict', {
      detail: 'claimant binding changed',
    });
  }
  const target = claim.target_name_norm;
  const targetCallsign = claim.target_callsign;
  let holder: PlayerRow | null = null;
  if (claim.target_holder_player_id) {
    holder = await dbFirst<PlayerRow>(
      runtime.db,
      'SELECT * FROM players WHERE id = ?',
      claim.target_holder_player_id,
    );
  }
  if (!holder) {
    holder = await dbFirst<PlayerRow>(
      runtime.db,
      'SELECT * FROM players WHERE name_norm = ?',
      target,
    );
  }
  const isSelfClaim =
    claimant.name_norm === target && (!holder || holder.id === claimant.id);
  if (holder && holder.id !== claimant.id) {
    if (holder.status !== 'active') {
      throw new ProblemError(409, 'claim_conflict', {
        detail: 'holder not active',
      });
    }
    if (
      claim.target_holder_binding_version !== null &&
      holder.binding_version !== claim.target_holder_binding_version
    ) {
      throw new ProblemError(409, 'claim_conflict', {
        detail: 'holder binding changed',
      });
    }
    const holderOpen = await dbFirst<{ id: string }>(
      runtime.db,
      `SELECT id FROM tickets WHERE player_id = ? AND status = 'open' LIMIT 1`,
      holder.id,
    );
    if (holderOpen) {
      throw new ProblemError(409, 'claim_conflict', {
        detail: 'holder has open ticket',
      });
    }
  }
  const claimantOpen = await dbFirst<{ id: string }>(
    runtime.db,
    `SELECT id FROM tickets WHERE player_id = ? AND status = 'open' LIMIT 1`,
    claimant.id,
  );
  if (claimantOpen) {
    throw new ProblemError(409, 'claim_conflict', {
      detail: 'claimant has open ticket',
    });
  }

  const statements: SqlStatement[] = [];
  const events: Array<{
    type: string;
    playerId?: string;
    otherPlayerId?: string;
    version?: number;
    state?: string;
    nameHmac?: string;
  }> = [];

  if (isSelfClaim) {
    const newCallsign = claimant.station_callsign ?? targetCallsign;
    const continent = resolveContinent(newCallsign);
    const hmac = await callsignTombstoneHmac(runtime.config, target);
    const newVersion = claimant.binding_version + 1;
    statements.push(
      stmt(
        `UPDATE players SET callsign_verified = 1, station_callsign = COALESCE(station_callsign, ?),
           name_norm = COALESCE(name_norm, ?), station_continent = COALESCE(station_continent, ?),
           binding_version = binding_version + 1, claim_only = 0,
           display_name = COALESCE(display_name, ?)
         WHERE id = ? AND binding_version = ?`,
        newCallsign,
        target,
        continent,
        newCallsign,
        claimant.id,
        claimant.binding_version,
      ),
    );
    statements.push(tombstoneDeleteStatement(hmac));
    statements.push(
      ...(await computePlayerRecomputeStatements(runtime.db, claimant.id, now)),
    );
    statements.push(bumpCacheEpochStatement(now));
    statements.push(
      stmt(
        `UPDATE callsign_claims SET status = 'approved', approver = ?, decided_at = ?,
           updated_at = ?, decision_note = ?
         WHERE id = ? AND status = 'pending'`,
        ctx.actor,
        now,
        now,
        note,
        claimId,
      ),
    );
    statements.push(
      auditInsertStatement(now, {
        actor: ctx.actor,
        action: 'claim_approve',
        target: claimId,
        before: { status: 'pending' },
        after: {
          status: 'approved',
          inPlace: true,
          bindingVersion: newVersion,
        },
        reason: note ?? ctx.reason ?? null,
        requestId: ctx.requestId ?? null,
      }),
    );
    events.push({
      type: 'claim_grant',
      playerId: claimant.id,
      version: newVersion,
      state: 'verified_in_place',
      nameHmac: hmac,
    });
  } else {
    const claimHmac = await callsignTombstoneHmac(runtime.config, target);
    const claimantPrevCallsign = claimant.station_callsign;
    const claimantPrevName = claimant.name_norm ?? claimantPrevCallsign;
    const claimantPrevHmac = claimantPrevName
      ? await callsignTombstoneHmac(runtime.config, claimantPrevName)
      : null;
    const claimantNewVersion = claimant.binding_version + 1;
    const continent = resolveContinent(targetCallsign);
    if (!continent) throw new ProblemError(409, 'claim_conflict');
    let holderId: string | null = null;
    if (holder && holder.id !== claimant.id) {
      holderId = holder.id;
      const holderHmac = await callsignTombstoneHmac(runtime.config, target);
      const holderNewVersion = holder.binding_version + 1;
      statements.push(
        stmt(
          `UPDATE players SET station_callsign = NULL, name_norm = NULL, station_continent = NULL,
             callsign_verified = 0,
             display_name = CASE WHEN display_name = station_callsign THEN NULL ELSE display_name END,
             binding_version = binding_version + 1
           WHERE id = ? AND binding_version = ? AND name_norm = ?
             AND NOT EXISTS (SELECT 1 FROM tickets t WHERE t.player_id = players.id AND t.status = 'open')`,
          holder.id,
          holder.binding_version,
          target,
        ),
      );
      // Permanently exclude all historical runs from the disputed callsign binding.
      const disputedRuns = await dbAll<{ id: string }>(
        runtime.db,
        'SELECT id FROM runs WHERE player_id = ? AND station_callsign = ? AND leaderboard_eligible = 1',
        holder.id,
        targetCallsign,
      );
      statements.push(
        stmt(
          `UPDATE runs SET leaderboard_eligible = 0
           WHERE player_id = ? AND station_callsign = ? AND leaderboard_eligible = 1`,
          holder.id,
          targetCallsign,
        ),
      );
      for (const run of disputedRuns) {
        events.push({
          type: 'eligibility_revoke',
          playerId: holder.id,
          entityId: run.id,
          state: 'ineligible',
        } as never);
      }
      statements.push(
        ...(await computePlayerRecomputeStatements(runtime.db, holder.id, now)),
      );
      events.push({
        type: 'claim_release',
        playerId: holder.id,
        version: holderNewVersion,
        state: 'released',
        nameHmac: holderHmac,
      });
    }
    // Clear target tombstone (misplaced tombstone is resolved by approved claim).
    statements.push(tombstoneDeleteStatement(claimHmac));
    if (claimantPrevHmac && claimantPrevName) {
      statements.push(
        tombstoneInsertStatement(
          claimantPrevHmac,
          runtime.config.tombstoneKeyVersion,
          'claim',
          now,
        ),
      );
      events.push({
        type: 'tombstone_create',
        playerId: claimant.id,
        state: 'claim',
        nameHmac: claimantPrevHmac,
      });
    }
    statements.push(
      stmt(
        `UPDATE players SET station_callsign = ?, name_norm = ?, station_continent = ?,
           callsign_verified = 1, callsign_changed_at = ?, binding_version = binding_version + 1,
           claim_only = 0,
           display_name = CASE
             WHEN display_name IS NULL OR display_name = station_callsign THEN ?
             ELSE display_name
           END
         WHERE id = ? AND binding_version = ?
           AND NOT EXISTS (SELECT 1 FROM tickets t WHERE t.player_id = players.id AND t.status = 'open')`,
        targetCallsign,
        target,
        continent,
        now,
        targetCallsign,
        claimant.id,
        claimant.binding_version,
      ),
    );
    statements.push(
      ...(await computePlayerRecomputeStatements(runtime.db, claimant.id, now)),
    );
    statements.push(bumpCacheEpochStatement(now));
    statements.push(
      stmt(
        `UPDATE callsign_claims SET status = 'approved', approver = ?, decided_at = ?,
           updated_at = ?, decision_note = ?
         WHERE id = ? AND status = 'pending'`,
        ctx.actor,
        now,
        now,
        note,
        claimId,
      ),
    );
    statements.push(
      auditInsertStatement(now, {
        actor: ctx.actor,
        action: 'claim_approve',
        target: claimId,
        before: { status: 'pending' },
        after: {
          status: 'approved',
          claimantVersion: claimantNewVersion,
          holderId,
        },
        reason: note ?? ctx.reason ?? null,
        requestId: ctx.requestId ?? null,
      }),
    );
    events.push({
      type: 'claim_grant',
      playerId: claimant.id,
      version: claimantNewVersion,
      state: 'bound',
      nameHmac: claimHmac,
    });
  }

  const result = await runWithSecurityLog(
    runtime,
    {
      type: 'claim_decision',
      playerId: claimant.id,
      entityId: claimId,
      state: 'approved',
    },
    async () => {
      try {
        await dbBatch(runtime.db, statements);
      } catch (err) {
        if (isUniqueConstraintError(err)) {
          throw new ProblemError(409, 'claim_conflict');
        }
        throw err;
      }
      const refreshedClaim = await dbFirst<ClaimRow>(
        runtime.db,
        'SELECT * FROM callsign_claims WHERE id = ?',
        claimId,
      );
      if (!refreshedClaim || refreshedClaim.status !== 'approved') {
        throw new ProblemError(409, 'claim_conflict');
      }
      return refreshedClaim;
    },
  );
  void result;
  // Append additional security log events for both sides (best effort append with committed).
  for (const event of events) {
    try {
      await runtime.external.securityLog.append({
        eventId: randomId('evt_'),
        phase: 'committed',
        ts: now,
        ...event,
      });
    } catch {
      // Reconcile worklist will handle missing secondary events conservatively.
    }
  }
  return { claimId, status: 'approved' };
}

export async function runAdminAction(
  runtime: AppRuntime,
  action: string,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  switch (action) {
    case 'review':
      return actionReview(runtime, ctx);
    case 'ban':
      return actionBanUnban(runtime, ctx, true);
    case 'unban':
      return actionBanUnban(runtime, ctx, false);
    case 'hide':
      return actionHideUnhide(runtime, ctx, true);
    case 'unhide':
      return actionHideUnhide(runtime, ctx, false);
    case 'reset_recovery':
      return actionResetRecovery(runtime, ctx);
    case 'revoke_pack':
      return actionRevokePack(runtime, ctx);
    case 'rebind_manifest':
      return actionRebindManifest(runtime, ctx);
    case 'flags':
      return actionFlags(runtime, ctx);
    case 'reconcile':
      return actionReconcile(runtime, ctx);
    case 'purge':
      return actionPurge(runtime, ctx);
    case 'unfreeze':
      return actionUnfreeze(runtime, ctx);
    case 'claim_decision':
      return actionClaimDecision(runtime, ctx);
    case 'close_unresolved':
      return actionCloseUnresolved(runtime, ctx);
    default:
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'unknown admin action',
      });
  }
}

async function actionCloseUnresolved(
  runtime: AppRuntime,
  ctx: AdminActionContext,
): Promise<Record<string, unknown>> {
  const { closeUnresolvedQuarantine } = await import('./queue.ts');
  const closed = await closeUnresolvedQuarantine(runtime.db, runtime.now);
  await writeAudit(runtime.db, runtime.now, {
    actor: ctx.actor,
    action: 'close_unresolved',
    target: 'quarantine_queue',
    after: { closed },
    reason: ctx.reason ?? null,
    requestId: ctx.requestId ?? null,
  });
  return { closed };
}
