// Admin HTTP routes: dual approval workflow, audit listing, quarantine queue, supply
// and sampling reports.

import { changesOf, dbAll, dbBatch, dbFirst, dbRun } from '../db/client.ts';
import { auditInsertStatement, listAudit } from '../domain/audit.ts';
import type { ApprovalRow } from '../domain/models.ts';
import {
  assertExactKeys,
  isPlainObject,
  readJsonObject,
} from '../http/body.ts';
import { jsonResponse, ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { startOfUtcDay } from '../protocol/board.ts';
import { randomId } from '../protocol/crypto.ts';
import { computeSupplyStatus } from '../tickets/supply.ts';
import {
  ADMIN_ACTIONS,
  type AdminActionName,
  runAdminAction,
} from './actions.ts';
import { requireAdmin } from './auth.ts';
import { computeQuarantineQueue, generateTop10Sampling } from './queue.ts';

const APPROVAL_TTL_MS = 24 * 3_600_000;

function parseParamsJson(raw: string): Record<string, unknown> {
  try {
    const parsed = JSON.parse(raw) as unknown;
    if (isPlainObject(parsed)) return parsed;
  } catch {
    // fall through
  }
  return {};
}

export async function handleCreateApproval(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const admin = await requireAdmin(runtime, request);
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    maxStringChars: 2048,
  });
  assertExactKeys(
    body,
    ['action', 'target', 'params', 'reason'],
    ['action', 'target'],
  );
  if (
    typeof body.action !== 'string' ||
    !(ADMIN_ACTIONS as readonly string[]).includes(body.action)
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'action invalid',
    });
  }
  if (
    typeof body.target !== 'string' ||
    body.target.length === 0 ||
    body.target.length > 256
  ) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'target invalid',
    });
  }
  let params: Record<string, unknown> = {};
  if (body.params !== undefined) {
    if (!isPlainObject(body.params)) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'params must be object',
      });
    }
    params = body.params;
  }
  let reason: string | null = null;
  if (body.reason !== undefined) {
    if (typeof body.reason !== 'string' || body.reason.length > 512) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'reason invalid',
      });
    }
    reason = body.reason;
  }
  const now = runtime.now;
  const approvalId = randomId('apr_');
  const expiresAt = now + APPROVAL_TTL_MS;
  await dbBatch(runtime.db, [
    {
      sql: `INSERT INTO admin_approvals
              (id, action, target, params_json, proposer, status, reason, created_at, expires_at)
            VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?)`,
      params: [
        approvalId,
        body.action,
        body.target,
        JSON.stringify(params),
        admin.sub,
        reason,
        now,
        expiresAt,
      ],
    },
    auditInsertStatement(now, {
      actor: admin.sub,
      action: 'approval_create',
      target: approvalId,
      after: { action: body.action, target: body.target },
      reason,
      requestId: runtime.ctx.requestId,
    }),
  ]);
  return jsonResponse(
    {
      approvalId,
      id: approvalId,
      status: 'pending',
      action: body.action,
      target: body.target,
      expiresAt,
    },
    201,
  );
}

export async function handleApproveApproval(
  runtime: AppRuntime,
  request: Request,
  approvalId: string,
): Promise<Response> {
  const admin = await requireAdmin(runtime, request);
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    allowEmpty: true,
  });
  assertExactKeys(body, ['note'], []);
  const approval = await dbFirst<ApprovalRow>(
    runtime.db,
    'SELECT * FROM admin_approvals WHERE id = ?',
    approvalId,
  );
  if (!approval) throw new ProblemError(404, 'not_found');
  if (approval.proposer === admin.sub) {
    throw new ProblemError(403, 'approval_forbidden');
  }
  if (approval.status !== 'pending') {
    throw new ProblemError(409, 'approval_conflict');
  }
  if (approval.expires_at <= runtime.now) {
    await dbRun(
      runtime.db,
      `UPDATE admin_approvals SET status = 'expired' WHERE id = ? AND status = 'pending'`,
      approvalId,
    );
    throw new ProblemError(410, 'approval_expired');
  }
  const params = parseParamsJson(approval.params_json);
  const actionCtx = {
    actor: admin.sub,
    proposer: approval.proposer,
    requestId: runtime.ctx.requestId,
    reason:
      typeof body.note === 'string'
        ? body.note
        : (approval.reason ?? undefined),
    target: approval.target,
    params,
  };
  let result: Record<string, unknown>;
  try {
    result = await runAdminAction(
      runtime,
      approval.action as AdminActionName,
      actionCtx,
    );
  } catch (err) {
    const code = err instanceof ProblemError ? err.code : 'action_failed';
    await dbRun(
      runtime.db,
      `UPDATE admin_approvals SET status = 'failed', approver = ?, approved_at = ?, result_json = ?
       WHERE id = ? AND status = 'pending'`,
      admin.sub,
      runtime.now,
      JSON.stringify({ error: code }),
      approvalId,
    );
    await dbRun(
      runtime.db,
      `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
       VALUES (?, ?, 'approval_failed', ?, ?, ?, ?, ?, ?)`,
      randomId('aud_'),
      admin.sub,
      approvalId,
      JSON.stringify({ action: approval.action }),
      JSON.stringify({ error: code }),
      approval.reason,
      runtime.ctx.requestId,
      runtime.now,
    );
    throw err;
  }
  const now = runtime.now;
  const updateResult = await dbRun(
    runtime.db,
    `UPDATE admin_approvals
     SET status = 'approved', approver = ?, approved_at = ?, result_json = ?
     WHERE id = ? AND status = 'pending'`,
    admin.sub,
    now,
    JSON.stringify(result),
    approvalId,
  );
  if (changesOf(updateResult) !== 1) {
    throw new ProblemError(409, 'approval_conflict');
  }
  await dbRun(
    runtime.db,
    `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
     VALUES (?, ?, 'approval_approved', ?, ?, ?, ?, ?, ?)`,
    randomId('aud_'),
    admin.sub,
    approvalId,
    JSON.stringify({ action: approval.action, proposer: approval.proposer }),
    JSON.stringify({ status: 'approved' }),
    approval.reason,
    runtime.ctx.requestId,
    now,
  );
  return jsonResponse({
    approvalId,
    id: approvalId,
    status: 'approved',
    action: approval.action,
    result,
  });
}

export async function handleRejectApproval(
  runtime: AppRuntime,
  request: Request,
  approvalId: string,
): Promise<Response> {
  const admin = await requireAdmin(runtime, request);
  await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    allowEmpty: true,
  });
  const approval = await dbFirst<ApprovalRow>(
    runtime.db,
    'SELECT * FROM admin_approvals WHERE id = ?',
    approvalId,
  );
  if (!approval) throw new ProblemError(404, 'not_found');
  if (approval.status !== 'pending') {
    throw new ProblemError(409, 'approval_conflict');
  }
  const now = runtime.now;
  await dbBatch(runtime.db, [
    {
      sql: `UPDATE admin_approvals SET status = 'rejected', approver = ?, approved_at = ?
            WHERE id = ? AND status = 'pending'`,
      params: [admin.sub, now, approvalId],
    },
    auditInsertStatement(now, {
      actor: admin.sub,
      action: 'approval_reject',
      target: approvalId,
      before: { status: 'pending' },
      after: { status: 'rejected' },
      requestId: runtime.ctx.requestId,
    }),
  ]);
  return jsonResponse({
    approvalId,
    id: approvalId,
    status: 'rejected',
  });
}

export async function handleListApprovals(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  await requireAdmin(runtime, request);
  const url = new URL(request.url);
  const status = url.searchParams.get('status');
  const rows = status
    ? await dbAll<ApprovalRow>(
        runtime.db,
        'SELECT * FROM admin_approvals WHERE status = ? ORDER BY created_at DESC LIMIT 100',
        status,
      )
    : await dbAll<ApprovalRow>(
        runtime.db,
        'SELECT * FROM admin_approvals ORDER BY created_at DESC LIMIT 100',
      );
  return jsonResponse({
    approvals: rows.map((row) => ({
      id: row.id,
      action: row.action,
      target: row.target,
      params: parseParamsJson(row.params_json),
      proposer: row.proposer,
      status: row.status,
      reason: row.reason,
      createdAt: row.created_at,
      expiresAt: row.expires_at,
      approver: row.approver,
      approvedAt: row.approved_at,
      result: row.result_json ? parseParamsJson(row.result_json) : null,
    })),
  });
}

export async function handleListAudit(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  await requireAdmin(runtime, request);
  const url = new URL(request.url);
  const limitRaw = url.searchParams.get('limit');
  const limit = limitRaw && /^[0-9]+$/.test(limitRaw) ? Number(limitRaw) : 50;
  const cursor = url.searchParams.get('cursor');
  const rows = await listAudit(runtime.db, limit, cursor);
  return jsonResponse({ entries: rows });
}

export async function handleQuarantineQueue(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  await requireAdmin(runtime, request);
  const url = new URL(request.url);
  const includeClosed = url.searchParams.get('includeClosed') === '1';
  const items = await computeQuarantineQueue(runtime.db, runtime.now, {
    includeClosed,
  });
  return jsonResponse({
    now: runtime.now,
    total: items.length,
    items,
  });
}

export async function handleAdminSupply(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  await requireAdmin(runtime, request);
  const status = await computeSupplyStatus(
    runtime.db,
    runtime.now,
    runtime.config,
  );
  return jsonResponse(status);
}

export async function handleAdminSampling(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  await requireAdmin(runtime, request);
  const url = new URL(request.url);
  const dayParam = url.searchParams.get('day');
  let dayStart = startOfUtcDay(runtime.now);
  if (dayParam && /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(dayParam)) {
    const parsed = Date.parse(`${dayParam}T00:00:00.000Z`);
    if (!Number.isNaN(parsed)) dayStart = parsed;
  }
  const report = await generateTop10Sampling(
    runtime.db,
    runtime.config,
    dayStart,
    runtime.now,
  );
  return jsonResponse(report);
}
