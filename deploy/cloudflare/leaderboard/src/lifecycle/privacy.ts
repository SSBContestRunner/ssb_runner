// Account lifecycle: callsign change, claim application, privacy toggle, run
// hide/unhide, deletion request/cancel.

import {
  changesOf,
  dbBatch,
  dbFirst,
  dbRun,
  isUniqueConstraintError,
  type SqlStatement,
  stmt,
} from '../db/client.ts';
import { auditInsertStatement } from '../domain/audit.ts';
import { setRuntimeFlag } from '../domain/flags.ts';
import type { PlayerRow, RunRow, TicketRow } from '../domain/models.ts';
import { runWithSecurityLog } from '../domain/securityLog.ts';
import {
  assertPlayerNotPending,
  requireAuth,
  verifyCredential,
} from '../http/auth.ts';
import { assertExactKeys, readJsonObject } from '../http/body.ts';
import { jsonResponse, ProblemError } from '../http/problem.ts';
import { checkRateLimit } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { enforceCsrf } from '../http/security.ts';
import { meResponseBody } from '../identity/service.ts';
import {
  bumpCacheEpochStatement,
  computePlayerRecomputeStatements,
  recomputeForEndedAt,
} from '../leaderboard/recompute.ts';
import { dayKey } from '../protocol/board.ts';
import { normalizeCallsign } from '../protocol/callsign.ts';
import {
  generateRecoveryCode,
  randomId,
  sha256Hex,
  timingSafeEqualString,
} from '../protocol/crypto.ts';
import { validateCallsignBinding } from './callsign.ts';
import {
  recordRecoveryFailure,
  recoveryCodeMatches,
  verifyRecoveryCodeOrThrow,
} from './recovery.ts';

export interface VisibilityChangeResult {
  run: RunRow;
  changed: boolean;
}

/**
 * Shared visibility write used by user hide/unhide and admin hide/unhide. Performs
 * conditional visibility update + canonical board recompute + cache epoch + audit in
 * one D1 batch under the external security log protocol.
 */
export async function changeRunVisibility(
  runtime: AppRuntime,
  options: {
    runId: string;
    ownerPlayerId?: string;
    visibility: 'hidden' | 'public';
    hiddenBy: 'self' | 'admin' | null;
    actor: string;
    action: string;
    reason: string;
    requestId?: string;
  },
): Promise<VisibilityChangeResult> {
  const now = runtime.now;
  const run = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ?',
    options.runId,
  );
  if (!run) throw new ProblemError(404, 'not_found');
  if (options.ownerPlayerId && run.player_id !== options.ownerPlayerId) {
    throw new ProblemError(404, 'not_found');
  }
  if (run.status !== 'verified' && run.status !== 'quarantined') {
    throw new ProblemError(404, 'not_found');
  }
  if (run.visibility === options.visibility) {
    return { run, changed: false };
  }
  if (run.ended_at === null) {
    throw new ProblemError(503, 'not_committed');
  }
  const fromVisibility = run.visibility;
  const statements: SqlStatement[] = [];
  if (options.visibility === 'hidden') {
    statements.push(
      stmt(
        `UPDATE runs SET visibility = 'hidden', hidden_at = ?, hidden_by = ?, unhidden_at = NULL
         WHERE id = ? AND visibility = 'public' AND status IN ('verified', 'quarantined')`,
        now,
        options.hiddenBy,
        run.id,
      ),
    );
  } else {
    statements.push(
      stmt(
        `UPDATE runs SET visibility = 'public', hidden_at = NULL, hidden_by = NULL, unhidden_at = ?
         WHERE id = ? AND visibility = 'hidden' AND status IN ('verified', 'quarantined')`,
        now,
        run.id,
      ),
    );
  }
  statements.push(
    ...recomputeForEndedAt(run.player_id, run.board_key, run.ended_at, now),
  );
  statements.push(
    bumpCacheEpochStatement(now, {
      sql: 'EXISTS (SELECT 1 FROM runs WHERE id = ? AND visibility = ?)',
      params: [run.id, options.visibility],
    }),
  );
  statements.push(
    auditInsertStatement(now, {
      actor: options.actor,
      action: options.action,
      target: run.id,
      before: { visibility: fromVisibility },
      after: { visibility: options.visibility },
      reason: options.reason,
      requestId: options.requestId ?? null,
    }),
  );
  const updated = await runWithSecurityLog(
    runtime,
    {
      type: options.action,
      playerId: run.player_id,
      entityId: run.id,
      state: options.visibility,
      reason: options.reason,
    },
    async () => {
      await dbBatch(runtime.db, statements);
      const refreshed = await dbFirst<RunRow>(
        runtime.db,
        'SELECT * FROM runs WHERE id = ?',
        run.id,
      );
      if (!refreshed) throw new ProblemError(503, 'not_committed');
      return refreshed;
    },
  );
  return {
    run: updated,
    changed: updated.visibility === options.visibility,
  };
}

export async function handleUserRunVisibility(
  runtime: AppRuntime,
  request: Request,
  runId: string,
  visibility: 'hidden' | 'public',
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'run_visibility',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['recoveryCode']);
  await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
  const run = await dbFirst<RunRow>(
    runtime.db,
    'SELECT * FROM runs WHERE id = ? AND player_id = ?',
    runId,
    player.id,
  );
  if (!run) throw new ProblemError(404, 'not_found');
  if (run.status !== 'verified' && run.status !== 'quarantined') {
    throw new ProblemError(404, 'not_found');
  }
  const result = await changeRunVisibility(runtime, {
    runId,
    ownerPlayerId: player.id,
    visibility,
    hiddenBy: visibility === 'hidden' ? 'self' : null,
    actor: `player:${player.id}`,
    action: visibility === 'hidden' ? 'run_hide' : 'run_unhide',
    reason: 'self',
    requestId: runtime.ctx.requestId,
  });
  return jsonResponse({
    runId: result.run.id,
    visibility: result.run.visibility,
  });
}

export async function handlePrivacy(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'privacy',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['hideCallsign', 'recoveryCode']);
  if (typeof body.hideCallsign !== 'boolean') {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'hideCallsign must be boolean',
    });
  }
  await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
  const hide = body.hideCallsign ? 1 : 0;
  const now = runtime.now;
  const updated = await runWithSecurityLog(
    runtime,
    {
      type: 'hide_callsign',
      playerId: player.id,
      state: body.hideCallsign ? 'hidden' : 'shown',
    },
    async () => {
      const statements: SqlStatement[] = [
        stmt(
          `UPDATE players SET hide_callsign = ?
           WHERE id = ? AND recovery_hash = ?`,
          hide,
          player.id,
          player.recovery_hash,
        ),
        bumpCacheEpochStatement(now, {
          sql: 'EXISTS (SELECT 1 FROM players WHERE id = ? AND hide_callsign = ?)',
          params: [player.id, hide],
        }),
        auditInsertStatement(now, {
          actor: `player:${player.id}`,
          action: 'hide_callsign',
          target: player.id,
          before: { hideCallsign: player.hide_callsign === 1 },
          after: { hideCallsign: body.hideCallsign },
          reason: 'self',
          requestId: runtime.ctx.requestId,
        }),
      ];
      await dbBatch(runtime.db, statements);
      const refreshed = await dbFirst<PlayerRow>(
        runtime.db,
        'SELECT * FROM players WHERE id = ?',
        player.id,
      );
      if (!refreshed) throw new ProblemError(503, 'not_committed');
      return refreshed;
    },
  );
  return jsonResponse({ hideCallsign: updated.hide_callsign === 1 });
}

export async function handleCallsignChange(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  if (player.claim_only === 1 || !player.station_callsign) {
    throw new ProblemError(403, 'claim_only_account');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'callsign',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['callsign', 'recoveryCode']);
  await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
  const validation = await validateCallsignBinding(
    runtime.db,
    runtime.config,
    runtime.now,
    body.callsign,
    { excludePlayerId: player.id },
  );
  if (!validation.ok) {
    if (validation.reason === 'tombstoned' || validation.reason === 'taken') {
      throw new ProblemError(409, 'callsign_taken');
    }
    throw new ProblemError(400, 'invalid_callsign');
  }
  const newCallsign = validation.normalized;
  if (newCallsign === player.station_callsign) {
    throw new ProblemError(400, 'callsign_unchanged');
  }
  const boundAt = player.callsign_changed_at ?? player.created_at;
  const cooldownMs = 7 * 86_400_000;
  if (runtime.now - boundAt < cooldownMs) {
    throw new ProblemError(409, 'callsign_cooldown', {
      retryAfter: Math.max(
        1,
        Math.ceil((boundAt + cooldownMs - runtime.now) / 1000),
      ),
    });
  }
  const openTicket = await dbFirst<{ id: string }>(
    runtime.db,
    `SELECT id FROM tickets WHERE player_id = ? AND status = 'open' LIMIT 1`,
    player.id,
  );
  if (openTicket) throw new ProblemError(409, 'open_ticket_exists');
  const pendingOutbox = await dbFirst<{ run_id: string }>(
    runtime.db,
    `SELECT o.run_id FROM settlement_outbox o JOIN tickets t ON t.id = o.ticket_id
     WHERE t.player_id = ? AND o.confirmed_at IS NULL LIMIT 1`,
    player.id,
  );
  if (pendingOutbox) {
    throw new ProblemError(409, 'conflict', { detail: 'settlement_pending' });
  }
  const oldCallsign = player.station_callsign;
  const oldNameNorm = player.name_norm ?? oldCallsign;
  const { callsignTombstoneHmac } = await import('./callsign.ts');
  const oldHmac = await callsignTombstoneHmac(runtime.config, oldNameNorm);
  const newBindingVersion = player.binding_version + 1;
  const now = runtime.now;
  const guardSql = `id = ? AND binding_version = ? AND station_callsign = ? AND recovery_hash = ?
    AND NOT EXISTS (SELECT 1 FROM tickets t WHERE t.player_id = players.id AND t.status = 'open')
    AND NOT EXISTS (
      SELECT 1 FROM settlement_outbox o JOIN tickets t ON t.id = o.ticket_id
      WHERE t.player_id = players.id AND o.confirmed_at IS NULL
    )
    AND NOT EXISTS (SELECT 1 FROM players p2 WHERE p2.name_norm = ? AND p2.id <> ?)
    AND NOT EXISTS (SELECT 1 FROM deleted_callsigns dc WHERE dc.name_hmac = ? AND dc.purge_after > ?)`;
  const guardParams = [
    player.id,
    player.binding_version,
    oldCallsign,
    player.recovery_hash,
    newCallsign,
    player.id,
    validation.tombstoneHmac,
    now,
  ];
  const statements: SqlStatement[] = [
    stmt(
      `UPDATE players SET
         station_callsign = ?, name_norm = ?, station_continent = ?,
         callsign_changed_at = ?, binding_version = binding_version + 1,
         callsign_verified = 0,
         display_name = CASE WHEN display_name = station_callsign THEN ? ELSE display_name END
       WHERE ${guardSql}`,
      newCallsign,
      newCallsign,
      validation.continent,
      now,
      newCallsign,
      ...guardParams,
    ),
    stmt(
      `INSERT INTO deleted_callsigns (name_hmac, key_version, source, deleted_at, purge_after)
       SELECT ?, ?, 'change_callsign', ?, ?
       WHERE EXISTS (SELECT 1 FROM players WHERE id = ? AND binding_version = ?)`,
      oldHmac,
      runtime.config.tombstoneKeyVersion,
      now,
      now + 90 * 86_400_000,
      player.id,
      newBindingVersion,
    ),
    bumpCacheEpochStatement(now, {
      sql: 'EXISTS (SELECT 1 FROM players WHERE id = ? AND binding_version = ?)',
      params: [player.id, newBindingVersion],
    }),
    auditInsertStatement(now, {
      actor: `player:${player.id}`,
      action: 'callsign_change',
      target: player.id,
      before: { bindingVersion: player.binding_version },
      after: {
        bindingVersion: newBindingVersion,
        continent: validation.continent,
      },
      reason: 'self',
      requestId: runtime.ctx.requestId,
    }),
  ];
  const newBindingVersionFinal = newBindingVersion;
  const result = await runWithSecurityLog(
    runtime,
    {
      type: 'callsign_change',
      playerId: player.id,
      version: newBindingVersionFinal,
      state: 'changed',
      nameHmac: validation.tombstoneHmac,
    },
    async () => {
      let batchResults: import('../types.ts').D1Result[];
      try {
        batchResults = await dbBatch(runtime.db, statements);
      } catch (err) {
        if (isUniqueConstraintError(err)) {
          throw new ProblemError(409, 'callsign_taken');
        }
        throw err;
      }
      if (changesOf(batchResults[0]) !== 1) {
        const refreshed = await dbFirst<PlayerRow>(
          runtime.db,
          'SELECT * FROM players WHERE id = ?',
          player.id,
        );
        if (!refreshed) throw new ProblemError(503, 'not_committed');
        if (refreshed.binding_version !== newBindingVersionFinal) {
          // Concurrent change already applied; do not apply a second time.
          throw new ProblemError(409, 'conflict');
        }
        if (refreshed.name_norm === newCallsign) {
          throw new ProblemError(409, 'callsign_taken');
        }
        throw new ProblemError(409, 'conflict');
      }
      const refreshed = await dbFirst<PlayerRow>(
        runtime.db,
        'SELECT * FROM players WHERE id = ?',
        player.id,
      );
      if (!refreshed) throw new ProblemError(503, 'not_committed');
      return refreshed;
    },
  );
  return jsonResponse(await meResponseBody(runtime, result));
}

export async function handleClaimCreate(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'claim',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['callsign', 'evidenceRef']);
  const normalized = normalizeCallsign(body.callsign);
  if (!normalized.ok) throw new ProblemError(400, 'invalid_callsign');
  if (
    typeof body.evidenceRef !== 'string' ||
    body.evidenceRef.length === 0 ||
    body.evidenceRef.length > 256
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'evidenceRef invalid',
    });
  }
  const target = normalized.normalized;
  if (player.name_norm === target) {
    // In-place verification claim for the player's own callsign.
  }
  const holder = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE name_norm = ?',
    target,
  );
  const claimId = randomId('clm_');
  try {
    await dbRun(
      runtime.db,
      `INSERT INTO callsign_claims (
         id, claimant_player_id, target_callsign, target_name_norm, evidence_ref,
         status, claimant_binding_version, target_holder_player_id,
         target_holder_binding_version, created_at, updated_at
       ) VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?, ?)`,
      claimId,
      player.id,
      target,
      target,
      body.evidenceRef,
      player.binding_version,
      holder ? holder.id : null,
      holder ? holder.binding_version : null,
      runtime.now,
      runtime.now,
    );
  } catch (err) {
    if (isUniqueConstraintError(err)) {
      throw new ProblemError(409, 'claim_exists');
    }
    throw new ProblemError(503, 'not_committed');
  }
  return jsonResponse({ claimId, status: 'pending' }, 201);
}

const DELETE_GRACE_MS = 7 * 86_400_000;

export async function handleDeleteRequest(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'delete_request',
    [
      { kind: 'player', value: player.id },
      { kind: 'ip', value: runtime.ctx.ip },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['recoveryCode']);
  await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
  if (player.status === 'pending_deletion' && player.purge_after !== null) {
    return jsonResponse(
      { status: 'pending_deletion', purgeAfter: player.purge_after },
      202,
    );
  }
  const now = runtime.now;
  const purgeAfter = now + DELETE_GRACE_MS;
  const recompute = await computePlayerRecomputeStatements(
    runtime.db,
    player.id,
    now,
  );
  const statements: SqlStatement[] = [
    stmt(
      `UPDATE players SET status = 'pending_deletion', delete_requested_at = ?, purge_after = ?
       WHERE id = ? AND status = 'active' AND recovery_hash = ?`,
      now,
      purgeAfter,
      player.id,
      player.recovery_hash,
    ),
    ...recompute,
    bumpCacheEpochStatement(now, {
      sql: 'EXISTS (SELECT 1 FROM players WHERE id = ? AND status = ?)',
      params: [player.id, 'pending_deletion'],
    }),
    auditInsertStatement(now, {
      actor: `player:${player.id}`,
      action: 'delete_request',
      target: player.id,
      before: { status: player.status },
      after: { status: 'pending_deletion' },
      reason: 'self',
      requestId: runtime.ctx.requestId,
    }),
  ];
  const updated = await runWithSecurityLog(
    runtime,
    {
      type: 'delete_request',
      playerId: player.id,
      state: 'pending_deletion',
    },
    async () => {
      const results = await dbBatch(runtime.db, statements);
      const refreshed = await dbFirst<PlayerRow>(
        runtime.db,
        'SELECT * FROM players WHERE id = ?',
        player.id,
      );
      if (!refreshed) throw new ProblemError(503, 'not_committed');
      if (
        changesOf(results[0]) !== 1 &&
        refreshed.status !== 'pending_deletion'
      ) {
        throw new ProblemError(409, 'conflict');
      }
      return refreshed;
    },
  );
  return jsonResponse(
    {
      status: 'pending_deletion',
      purgeAfter: updated.purge_after ?? purgeAfter,
    },
    202,
  );
}

async function performDeleteCancel(
  runtime: AppRuntime,
  player: PlayerRow,
): Promise<Response> {
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  if (player.status === 'active') {
    return jsonResponse({ status: 'active' }, 200);
  }
  if (player.status !== 'pending_deletion') {
    throw new ProblemError(409, 'not_pending');
  }
  if (player.purge_after !== null && player.purge_after <= runtime.now) {
    throw new ProblemError(403, 'recovery_code_invalid');
  }
  const now = runtime.now;
  const recompute = await computePlayerRecomputeStatements(
    runtime.db,
    player.id,
    now,
  );
  const statements: SqlStatement[] = [
    stmt(
      `UPDATE players SET status = 'active', delete_requested_at = NULL, purge_after = NULL
       WHERE id = ? AND status = 'pending_deletion' AND recovery_hash = ?`,
      player.id,
      player.recovery_hash,
    ),
    ...recompute,
    bumpCacheEpochStatement(now, {
      sql: 'EXISTS (SELECT 1 FROM players WHERE id = ? AND status = ?)',
      params: [player.id, 'active'],
    }),
    auditInsertStatement(now, {
      actor: `player:${player.id}`,
      action: 'delete_cancel',
      target: player.id,
      before: { status: 'pending_deletion' },
      after: { status: 'active' },
      reason: 'self',
      requestId: runtime.ctx.requestId,
    }),
  ];
  await runWithSecurityLog(
    runtime,
    {
      type: 'delete_cancel',
      playerId: player.id,
      state: 'active',
    },
    async () => {
      const results = await dbBatch(runtime.db, statements);
      const refreshed = await dbFirst<PlayerRow>(
        runtime.db,
        'SELECT * FROM players WHERE id = ?',
        player.id,
      );
      if (!refreshed) throw new ProblemError(503, 'not_committed');
      if (changesOf(results[0]) !== 1 && refreshed.status !== 'active') {
        throw new ProblemError(409, 'not_pending');
      }
      return refreshed;
    },
  );
  return jsonResponse({ status: 'active' }, 200);
}

export async function handleDeleteCancel(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const config = runtime.config;
  const credentials = await verifyCredential(runtime, request);
  if (credentials) {
    enforceCsrf(request, runtime.ctx, config, credentials.credentialType);
    const player = credentials.player;
    await checkRateLimit(
      runtime.db,
      config,
      'delete_cancel',
      [
        { kind: 'player', value: player.id },
        { kind: 'ip', value: runtime.ctx.ip },
      ],
      runtime.now,
    );
    const body = await readJsonObject(request, {
      maxBytes: config.payloadMaxBytes,
      maxStringChars: 512,
    });
    assertExactKeys(body, ['recoveryCode', 'playerId'], ['recoveryCode']);
    if (body.playerId !== undefined && body.playerId !== player.id) {
      throw new ProblemError(403, 'recovery_code_invalid');
    }
    await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
    return performDeleteCancel(runtime, player);
  }

  // Unauthenticated re-auth path: playerId + current recovery code, cancel-only.
  enforceCsrf(request, runtime.ctx, config, null);
  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
    maxStringChars: 512,
  });
  assertExactKeys(body, ['playerId', 'recoveryCode']);
  if (
    typeof body.playerId !== 'string' ||
    typeof body.recoveryCode !== 'string'
  ) {
    throw new ProblemError(403, 'invalid_credentials');
  }
  await checkRateLimit(
    runtime.db,
    config,
    'delete_cancel',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: body.playerId.slice(0, 64) },
    ],
    runtime.now,
  );
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    body.playerId,
  );
  if (
    !player ||
    player.status !== 'pending_deletion' ||
    (player.purge_after !== null && player.purge_after <= runtime.now)
  ) {
    throw new ProblemError(403, 'invalid_credentials');
  }
  const matches = await recoveryCodeMatches(player, body.recoveryCode);
  if (!matches) {
    await recordRecoveryFailure(runtime, player.id);
    throw new ProblemError(403, 'invalid_credentials');
  }
  try {
    return await performDeleteCancel(runtime, player);
  } catch (err) {
    if (err instanceof ProblemError) {
      throw new ProblemError(403, 'invalid_credentials');
    }
    throw err;
  }
}
