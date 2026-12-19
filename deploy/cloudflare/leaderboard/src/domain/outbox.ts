// Settlement outbox confirmation against the external append-only settlement log.

import { dbFirst, dbRun, stmt } from '../db/client.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { randomId } from '../protocol/crypto.ts';
import { setRuntimeFlag } from './flags.ts';
import type { OutboxRow } from './models.ts';

export type OutboxConfirmResult =
  | { status: 'confirmed' }
  | { status: 'pending' }
  | { status: 'conflict' | 'missing' };

export async function confirmOutboxRow(
  runtime: AppRuntime,
  row: OutboxRow | null,
): Promise<OutboxConfirmResult> {
  if (!row) return { status: 'missing' };
  if (row.confirmed_at !== null) return { status: 'confirmed' };
  try {
    await runtime.external.settlementLog.append({
      eventId: row.event_id,
      digest: row.outcome_digest,
      encryptedSummary: row.encrypted_summary,
      ts: row.created_at,
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (/conflict|digest/i.test(message)) {
      try {
        await dbRun(
          runtime.db,
          `INSERT INTO integrity_incidents (id, kind, manifest_version, pack_hash, detail_json, created_at)
           VALUES (?, 'settlement_digest_conflict', NULL, NULL, ?, ?)`,
          randomId('inc_'),
          JSON.stringify({ eventId: row.event_id }),
          runtime.now,
        );
        await setRuntimeFlag(
          runtime.db,
          'settlement_frozen',
          'true',
          runtime.now,
          'system',
        );
      } catch {
        // Freeze bookkeeping is best effort; caller still reports pending.
      }
      return { status: 'conflict' };
    }
    return { status: 'pending' };
  }
  try {
    await dbRun(
      runtime.db,
      'UPDATE settlement_outbox SET confirmed_at = ? WHERE event_id = ? AND confirmed_at IS NULL',
      runtime.now,
      row.event_id,
    );
  } catch {
    return { status: 'pending' };
  }
  return { status: 'confirmed' };
}

export async function getOutboxByRunId(
  runtime: AppRuntime,
  runId: string,
): Promise<OutboxRow | null> {
  return dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE run_id = ?',
    runId,
  );
}

export async function getOutboxByTicketId(
  runtime: AppRuntime,
  ticketId: string,
): Promise<OutboxRow | null> {
  return dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
    ticketId,
  );
}

export async function confirmOutboxByEventId(
  runtime: AppRuntime,
  eventId: string,
): Promise<OutboxConfirmResult> {
  const row = await dbFirst<OutboxRow>(
    runtime.db,
    'SELECT * FROM settlement_outbox WHERE event_id = ?',
    eventId,
  );
  return confirmOutboxRow(runtime, row);
}

export async function confirmOutboxByRunId(
  runtime: AppRuntime,
  runId: string,
): Promise<OutboxConfirmResult> {
  const row = await getOutboxByRunId(runtime, runId);
  return confirmOutboxRow(runtime, row);
}

export async function confirmOutboxByTicketId(
  runtime: AppRuntime,
  ticketId: string,
): Promise<OutboxConfirmResult> {
  const row = await getOutboxByTicketId(runtime, ticketId);
  return confirmOutboxRow(runtime, row);
}

export function outboxInsertStatement(row: {
  runId: string;
  ticketId: string;
  eventId: string;
  digest: string;
  encryptedSummary: string;
  eventType:
    | 'accepted'
    | 'semantic_rejected'
    | 'malformed_rejected'
    | 'abandoned';
  createdAt: number;
}): { sql: string; params: unknown[] } {
  return stmt(
    `INSERT INTO settlement_outbox
       (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, NULL)
     ON CONFLICT(run_id) DO NOTHING`,
    row.runId,
    row.ticketId,
    row.eventId,
    row.digest,
    row.encryptedSummary,
    row.eventType,
    row.createdAt,
  );
}

/** Conditionally inserts the outbox row only if the ticket is in the expected state. */
export function guardedOutboxInsertStatement(
  row: {
    runId: string;
    ticketId: string;
    eventId: string;
    digest: string;
    encryptedSummary: string;
    eventType:
      | 'accepted'
      | 'semantic_rejected'
      | 'malformed_rejected'
      | 'abandoned';
    createdAt: number;
  },
  condition: { sql: string; params: unknown[] },
): { sql: string; params: unknown[] } {
  return stmt(
    `INSERT INTO settlement_outbox
       (run_id, ticket_id, event_id, outcome_digest, encrypted_summary, event_type, created_at, confirmed_at)
     SELECT ?, ?, ?, ?, ?, ?, ?, NULL
     WHERE EXISTS (${condition.sql})
     ON CONFLICT(run_id) DO NOTHING`,
    row.runId,
    row.ticketId,
    row.eventId,
    row.digest,
    row.encryptedSummary,
    row.eventType,
    row.createdAt,
    ...condition.params,
  );
}

export async function retryPendingOutbox(
  runtime: AppRuntime,
  limit = 50,
): Promise<{ confirmed: number; pending: number; conflicts: number }> {
  const rows = await runtime.db
    .prepare(
      `SELECT * FROM settlement_outbox WHERE confirmed_at IS NULL ORDER BY created_at ASC LIMIT ?`,
    )
    .bind(limit)
    .all<OutboxRow>();
  let confirmed = 0;
  let pending = 0;
  let conflicts = 0;
  for (const row of rows.results) {
    const result = await confirmOutboxRow(runtime, row);
    if (result.status === 'confirmed') confirmed += 1;
    else if (result.status === 'conflict') conflicts += 1;
    else pending += 1;
  }
  return { confirmed, pending, conflicts };
}
