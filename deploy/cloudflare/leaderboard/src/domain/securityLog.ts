// Security/lifecycle log protocol: intent -> D1 mutation -> committed/aborted.
// Credential changes return 2xx with the generated secret even if committed append
// fails (queued into security_log_repair). Ordinary state changes require committed
// confirmation before 2xx.

import { dbRun } from '../db/client.ts';
import type { SecurityLogEvent, SecurityPhase } from '../external/types.ts';
import { ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { randomId } from '../protocol/crypto.ts';

export type SecurityEventInput = Omit<
  SecurityLogEvent,
  'eventId' | 'phase' | 'ts'
> & {
  eventId?: string;
};

async function safeAppend(
  runtime: AppRuntime,
  event: SecurityLogEvent,
): Promise<boolean> {
  try {
    await runtime.external.securityLog.append(event);
    return true;
  } catch {
    return false;
  }
}

async function enqueueRepair(
  runtime: AppRuntime,
  event: SecurityLogEvent,
): Promise<void> {
  try {
    await dbRun(
      runtime.db,
      `INSERT INTO security_log_repair (event_id, payload_json, attempts, created_at, last_attempt_at)
       VALUES (?, ?, 0, ?, NULL)
       ON CONFLICT(event_id) DO NOTHING`,
      event.eventId,
      JSON.stringify(event),
      runtime.now,
    );
  } catch {
    // Best effort; reconcileAfterRestore treats intent-only conservatively.
  }
}

async function appendPhase(
  runtime: AppRuntime,
  base: SecurityLogEvent,
  phase: SecurityPhase,
): Promise<boolean> {
  try {
    await runtime.external.securityLog.append({ ...base, phase });
    return true;
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (/conflict/i.test(message)) {
      // Digest conflict freezes security log writes; surface as unavailable.
      throw new ProblemError(503, 'not_committed');
    }
    return false;
  }
}

export interface SecurityRunOptions {
  credential?: boolean;
}

export interface SecurityRunResult<T> {
  result: T;
  committedConfirmed: boolean;
}

/**
 * Executes a state/credential change with the external security log protocol.
 * - intent append failure: no D1 mutation, 503 not_committed.
 * - mutation explicit failure: aborted append (best effort), rethrow/503.
 * - committed append failure: credential ops still return the result (secret kept and
 *   committed event queued for repair); state ops throw 503 not_committed after D1
 *   commit and queue repair.
 */
export async function runWithSecurityLog<T>(
  runtime: AppRuntime,
  input: SecurityEventInput,
  mutate: () => Promise<T>,
  options: SecurityRunOptions = {},
): Promise<T> {
  const base: SecurityLogEvent = {
    ...input,
    eventId: input.eventId ?? randomId('evt_'),
    phase: 'intent',
    ts: runtime.now,
  };
  const intentOk = await appendPhase(runtime, base, 'intent');
  if (!intentOk) {
    throw new ProblemError(503, 'not_committed');
  }
  let result: T;
  try {
    result = await mutate();
  } catch (err) {
    await safeAppend(runtime, { ...base, phase: 'aborted', ts: runtime.now });
    if (err instanceof ProblemError) throw err;
    throw new ProblemError(503, 'not_committed');
  }
  const committedOk = await appendPhase(runtime, base, 'committed');
  if (!committedOk) {
    await enqueueRepair(runtime, {
      ...base,
      phase: 'committed',
      ts: runtime.now,
    });
    if (!options.credential) {
      throw new ProblemError(503, 'not_committed');
    }
  }
  return result;
}

/** Appends an informational/audit security event without failure coupling. */
export async function appendSecurityEvent(
  runtime: AppRuntime,
  input: SecurityEventInput,
  phase: SecurityPhase = 'committed',
): Promise<void> {
  const event: SecurityLogEvent = {
    ...input,
    eventId: input.eventId ?? randomId('evt_'),
    phase,
    ts: runtime.now,
  };
  const ok = await appendPhase(runtime, event, phase);
  if (!ok) {
    await enqueueRepair(runtime, event);
  }
}

export async function retrySecurityLogRepairs(
  runtime: AppRuntime,
  limit = 50,
): Promise<number> {
  const rows = await runtime.db
    .prepare(
      'SELECT event_id, payload_json FROM security_log_repair ORDER BY created_at ASC LIMIT ?',
    )
    .bind(limit)
    .all<{ event_id: string; payload_json: string }>();
  let confirmed = 0;
  for (const row of rows.results) {
    try {
      const event = JSON.parse(row.payload_json) as SecurityLogEvent;
      await runtime.external.securityLog.append(event);
      await dbRun(
        runtime.db,
        'DELETE FROM security_log_repair WHERE event_id = ?',
        row.event_id,
      );
      confirmed += 1;
    } catch {
      await dbRun(
        runtime.db,
        'UPDATE security_log_repair SET attempts = attempts + 1, last_attempt_at = ? WHERE event_id = ?',
        runtime.now,
        row.event_id,
      );
    }
  }
  return confirmed;
}
