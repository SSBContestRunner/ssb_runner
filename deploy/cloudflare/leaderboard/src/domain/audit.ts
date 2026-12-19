// Audit helpers. Audit rows never contain tokens, recovery codes, hashes or secrets.

import { dbAll, dbRun } from '../db/client.ts';
import { randomId } from '../protocol/crypto.ts';
import type { D1Database } from '../types.ts';

export interface AuditInput {
  actor: string;
  action: string;
  target: string;
  before?: Record<string, unknown> | null;
  after?: Record<string, unknown> | null;
  reason?: string | null;
  requestId?: string | null;
}

function safeJson(
  value: Record<string, unknown> | null | undefined,
): string | null {
  if (value === undefined || value === null) return null;
  return JSON.stringify(value);
}

export async function writeAudit(
  db: D1Database,
  now: number,
  input: AuditInput,
): Promise<string> {
  const id = randomId('aud_');
  await dbRun(
    db,
    `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id,
    input.actor,
    input.action,
    input.target,
    safeJson(input.before),
    safeJson(input.after),
    input.reason ?? null,
    input.requestId ?? null,
    now,
  );
  return id;
}

export function auditInsertStatement(
  now: number,
  input: AuditInput,
): { sql: string; params: unknown[] } {
  const id = randomId('aud_');
  return {
    sql: `INSERT INTO admin_audit (id, actor, action, target, before_json, after_json, reason, request_id, created_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    params: [
      id,
      input.actor,
      input.action,
      input.target,
      safeJson(input.before),
      safeJson(input.after),
      input.reason ?? null,
      input.requestId ?? null,
      now,
    ],
  };
}

export async function listAudit(
  db: D1Database,
  limit: number,
  cursor?: string | null,
): Promise<Record<string, unknown>[]> {
  const clamped = Math.min(Math.max(limit, 1), 200);
  if (cursor) {
    return dbAll(
      db,
      'SELECT * FROM admin_audit WHERE created_at < ? OR (created_at = ? AND id < ?) ORDER BY created_at DESC, id DESC LIMIT ?',
      cursor,
      cursor,
      cursor,
      clamped,
    );
  }
  return dbAll(
    db,
    'SELECT * FROM admin_audit ORDER BY created_at DESC, id DESC LIMIT ?',
    clamped,
  );
}
