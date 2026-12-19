// R2-backed append-only external log adapters. Keys are deterministic and immutable:
// a repeated append with identical payload is a duplicate; a differing payload for the
// same key raises ExternalLogConflictError (freeze condition).

import { sha256Hex } from '../protocol/crypto.ts';
import type { R2Bucket } from '../types.ts';
import {
  ExternalLogConflictError,
  ExternalLogUnavailableError,
  type IssueLedger,
  type IssueLedgerEvent,
  type SecurityLog,
  type SecurityLogEvent,
  type SettlementLog,
  type SettlementLogEvent,
} from './types.ts';

const ISSUE_PREFIX = 'issue-ledger/';
const SECURITY_PREFIX = 'security-log/';
const SETTLEMENT_PREFIX = 'settlement-log/';

interface StoredRecord<T> {
  event: T;
  digest: string;
}

function stableJson(value: unknown): string {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) {
    return `[${value.map((v) => stableJson(v)).join(',')}]`;
  }
  const record = value as Record<string, unknown>;
  const keys = Object.keys(record).sort();
  return `{${keys
    .map((key) => `${JSON.stringify(key)}:${stableJson(record[key])}`)
    .join(',')}}`;
}

async function readRecord<T>(
  r2: R2Bucket,
  key: string,
): Promise<StoredRecord<T> | null> {
  let object: Awaited<ReturnType<R2Bucket['get']>>;
  try {
    object = await r2.get(key);
  } catch {
    throw new ExternalLogUnavailableError('r2 read failed');
  }
  if (!object) return null;
  try {
    const parsed = JSON.parse(await object.text()) as StoredRecord<T>;
    if (!parsed || typeof parsed !== 'object' || !('event' in parsed)) {
      throw new Error('bad record');
    }
    return parsed;
  } catch {
    throw new ExternalLogUnavailableError('r2 record corrupt');
  }
}

async function writeRecord<T>(
  r2: R2Bucket,
  key: string,
  record: StoredRecord<T>,
): Promise<void> {
  try {
    await r2.put(key, JSON.stringify(record), {
      httpMetadata: { contentType: 'application/json' },
    });
  } catch {
    throw new ExternalLogUnavailableError('r2 write failed');
  }
}

export class R2IssueLedger implements IssueLedger {
  private readonly r2: R2Bucket;
  constructor(r2: R2Bucket) {
    this.r2 = r2;
  }

  async append(event: IssueLedgerEvent): Promise<'appended' | 'duplicate'> {
    const key = `${ISSUE_PREFIX}${event.ticketId}.json`;
    const digest = await sha256Hex(stableJson(event));
    const existing = await readRecord<IssueLedgerEvent>(this.r2, key);
    if (existing) {
      if (existing.digest !== digest) {
        throw new ExternalLogConflictError(
          event.ticketId,
          'issue ledger conflict',
        );
      }
      return 'duplicate';
    }
    await writeRecord(this.r2, key, { event, digest });
    return 'appended';
  }

  async get(ticketId: string): Promise<IssueLedgerEvent | null> {
    const record = await readRecord<IssueLedgerEvent>(
      this.r2,
      `${ISSUE_PREFIX}${ticketId}.json`,
    );
    return record ? record.event : null;
  }

  async list(): Promise<IssueLedgerEvent[]> {
    const out: IssueLedgerEvent[] = [];
    let cursor: string | undefined;
    try {
      do {
        const page = await this.r2.list({
          prefix: ISSUE_PREFIX,
          cursor,
          limit: 1000,
        });
        for (const object of page.objects) {
          const record = await readRecord<IssueLedgerEvent>(
            this.r2,
            object.key,
          );
          if (record) out.push(record.event);
        }
        cursor = page.truncated ? page.cursor : undefined;
      } while (cursor);
    } catch (err) {
      if (err instanceof ExternalLogConflictError) throw err;
      throw err instanceof ExternalLogUnavailableError
        ? err
        : new ExternalLogUnavailableError('issue ledger list failed');
    }
    out.sort((a, b) => a.seq - b.seq);
    return out;
  }
}

export class R2SecurityLog implements SecurityLog {
  private readonly r2: R2Bucket;
  constructor(r2: R2Bucket) {
    this.r2 = r2;
  }

  async append(event: SecurityLogEvent): Promise<'appended' | 'duplicate'> {
    const key = `${SECURITY_PREFIX}${event.eventId}/${event.phase}.json`;
    const digest = await sha256Hex(stableJson(event));
    const existing = await readRecord<SecurityLogEvent>(this.r2, key);
    if (existing) {
      if (existing.digest !== digest) {
        throw new ExternalLogConflictError(
          event.eventId,
          'security log conflict',
        );
      }
      return 'duplicate';
    }
    await writeRecord(this.r2, key, { event, digest });
    return 'appended';
  }

  async list(): Promise<SecurityLogEvent[]> {
    const out: SecurityLogEvent[] = [];
    let cursor: string | undefined;
    try {
      do {
        const page = await this.r2.list({
          prefix: SECURITY_PREFIX,
          cursor,
          limit: 1000,
        });
        for (const object of page.objects) {
          const record = await readRecord<SecurityLogEvent>(
            this.r2,
            object.key,
          );
          if (record) out.push(record.event);
        }
        cursor = page.truncated ? page.cursor : undefined;
      } while (cursor);
    } catch (err) {
      if (err instanceof ExternalLogConflictError) throw err;
      throw err instanceof ExternalLogUnavailableError
        ? err
        : new ExternalLogUnavailableError('security log list failed');
    }
    out.sort((a, b) => a.ts - b.ts);
    return out;
  }
}

export class R2SettlementLog implements SettlementLog {
  private readonly r2: R2Bucket;
  constructor(r2: R2Bucket) {
    this.r2 = r2;
  }

  async append(event: SettlementLogEvent): Promise<'appended' | 'duplicate'> {
    const key = `${SETTLEMENT_PREFIX}${event.eventId}.json`;
    const existing = await readRecord<SettlementLogEvent>(this.r2, key);
    if (existing) {
      if (existing.digest !== event.digest) {
        throw new ExternalLogConflictError(
          event.eventId,
          'settlement digest mismatch',
        );
      }
      return 'duplicate';
    }
    await writeRecord(this.r2, key, { event, digest: event.digest });
    return 'appended';
  }

  async get(eventId: string): Promise<SettlementLogEvent | null> {
    const record = await readRecord<SettlementLogEvent>(
      this.r2,
      `${SETTLEMENT_PREFIX}${eventId}.json`,
    );
    return record ? record.event : null;
  }

  async list(): Promise<SettlementLogEvent[]> {
    const out: SettlementLogEvent[] = [];
    let cursor: string | undefined;
    try {
      do {
        const page = await this.r2.list({
          prefix: SETTLEMENT_PREFIX,
          cursor,
          limit: 1000,
        });
        for (const object of page.objects) {
          const record = await readRecord<SettlementLogEvent>(
            this.r2,
            object.key,
          );
          if (record) out.push(record.event);
        }
        cursor = page.truncated ? page.cursor : undefined;
      } while (cursor);
    } catch (err) {
      if (err instanceof ExternalLogConflictError) throw err;
      throw err instanceof ExternalLogUnavailableError
        ? err
        : new ExternalLogUnavailableError('settlement log list failed');
    }
    return out;
  }
}

export function createR2External(env: {
  LEADERBOARD_LEDGER: R2Bucket;
  LEADERBOARD_SECURITY_LOG: R2Bucket;
  LEADERBOARD_SETTLEMENT_LOG: R2Bucket;
}): {
  issueLedger: R2IssueLedger;
  securityLog: R2SecurityLog;
  settlementLog: R2SettlementLog;
} {
  return {
    issueLedger: new R2IssueLedger(env.LEADERBOARD_LEDGER),
    securityLog: new R2SecurityLog(env.LEADERBOARD_SECURITY_LOG),
    settlementLog: new R2SettlementLog(env.LEADERBOARD_SETTLEMENT_LOG),
  };
}
