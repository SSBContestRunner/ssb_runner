// In-memory external log adapters with deterministic fault injection for tests.
// These adapters are test-only and never used as a production fallback.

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

export interface MemoryFaults {
  failNextAppend: number;
  dropNextResponse: number;
  failNextList: boolean;
  duplicateNextAppend: boolean;
}

function freshFaults(): MemoryFaults {
  return {
    failNextAppend: 0,
    dropNextResponse: 0,
    failNextList: false,
    duplicateNextAppend: false,
  };
}

export class MemoryIssueLedger implements IssueLedger {
  readonly events = new Map<string, IssueLedgerEvent>();
  readonly faults: MemoryFaults = freshFaults();

  async append(event: IssueLedgerEvent): Promise<'appended' | 'duplicate'> {
    if (this.faults.failNextAppend > 0) {
      this.faults.failNextAppend -= 1;
      throw new ExternalLogUnavailableError('injected append failure');
    }
    const existing = this.events.get(event.ticketId);
    if (existing) {
      if (JSON.stringify(existing) !== JSON.stringify(event)) {
        throw new ExternalLogConflictError(
          event.ticketId,
          'issue ledger conflict',
        );
      }
      return 'duplicate';
    }
    this.events.set(event.ticketId, { ...event });
    if (this.faults.duplicateNextAppend) {
      this.faults.duplicateNextAppend = false;
    }
    if (this.faults.dropNextResponse > 0) {
      this.faults.dropNextResponse -= 1;
      throw new ExternalLogUnavailableError('injected response drop');
    }
    return 'appended';
  }

  async get(ticketId: string): Promise<IssueLedgerEvent | null> {
    return this.events.get(ticketId) ?? null;
  }

  async list(): Promise<IssueLedgerEvent[]> {
    if (this.faults.failNextList) {
      this.faults.failNextList = false;
      throw new ExternalLogUnavailableError('injected list failure');
    }
    return [...this.events.values()].sort((a, b) => a.seq - b.seq);
  }
}

export class MemorySecurityLog implements SecurityLog {
  readonly events: SecurityLogEvent[] = [];
  readonly faults: MemoryFaults = freshFaults();

  async append(event: SecurityLogEvent): Promise<'appended' | 'duplicate'> {
    if (this.faults.failNextAppend > 0) {
      this.faults.failNextAppend -= 1;
      throw new ExternalLogUnavailableError('injected security log failure');
    }
    const existing = this.events.find(
      (e) => e.eventId === event.eventId && e.phase === event.phase,
    );
    if (existing) {
      if (JSON.stringify(existing) !== JSON.stringify(event)) {
        throw new ExternalLogConflictError(
          event.eventId,
          'security log conflict',
        );
      }
      return 'duplicate';
    }
    this.events.push({ ...event });
    if (this.faults.dropNextResponse > 0) {
      this.faults.dropNextResponse -= 1;
      throw new ExternalLogUnavailableError('injected security log drop');
    }
    return 'appended';
  }

  async list(): Promise<SecurityLogEvent[]> {
    if (this.faults.failNextList) {
      this.faults.failNextList = false;
      throw new ExternalLogUnavailableError(
        'injected security log list failure',
      );
    }
    return [...this.events];
  }
}

export class MemorySettlementLog implements SettlementLog {
  readonly events = new Map<string, SettlementLogEvent>();
  readonly faults: MemoryFaults = freshFaults();

  async append(event: SettlementLogEvent): Promise<'appended' | 'duplicate'> {
    if (this.faults.failNextAppend > 0) {
      this.faults.failNextAppend -= 1;
      throw new ExternalLogUnavailableError('injected settlement log failure');
    }
    const existing = this.events.get(event.eventId);
    if (existing) {
      if (existing.digest !== event.digest) {
        throw new ExternalLogConflictError(
          event.eventId,
          'settlement digest mismatch',
        );
      }
      if (
        existing.encryptedSummary !== event.encryptedSummary ||
        existing.ts !== event.ts
      ) {
        // Same event ID + digest but different ciphertext is still an idempotent replay
        // if digest matches; treat as duplicate only when digest matches.
        return 'duplicate';
      }
      return 'duplicate';
    }
    this.events.set(event.eventId, { ...event });
    if (this.faults.dropNextResponse > 0) {
      this.faults.dropNextResponse -= 1;
      throw new ExternalLogUnavailableError(
        'injected settlement response drop',
      );
    }
    return 'appended';
  }

  async get(eventId: string): Promise<SettlementLogEvent | null> {
    return this.events.get(eventId) ?? null;
  }

  async list(): Promise<SettlementLogEvent[]> {
    if (this.faults.failNextList) {
      this.faults.failNextList = false;
      throw new ExternalLogUnavailableError('injected settlement list failure');
    }
    return [...this.events.values()];
  }
}

export function createMemoryExternal(): {
  issueLedger: MemoryIssueLedger;
  securityLog: MemorySecurityLog;
  settlementLog: MemorySettlementLog;
} {
  return {
    issueLedger: new MemoryIssueLedger(),
    securityLog: new MemorySecurityLog(),
    settlementLog: new MemorySettlementLog(),
  };
}
