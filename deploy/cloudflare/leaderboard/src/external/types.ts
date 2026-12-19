// External append-only log interfaces (issue ledger, security/lifecycle log,
// settlement log). These stores live outside the D1 restore boundary.

export class ExternalLogConflictError extends Error {
  readonly eventId: string;
  constructor(eventId: string, message = 'external log digest conflict') {
    super(`${message}: ${eventId}`);
    this.name = 'ExternalLogConflictError';
    this.eventId = eventId;
  }
}

export class ExternalLogUnavailableError extends Error {
  constructor(message = 'external log unavailable') {
    super(message);
    this.name = 'ExternalLogUnavailableError';
  }
}

export interface IssueLedgerEvent {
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
}

export interface IssueLedger {
  append(event: IssueLedgerEvent): Promise<'appended' | 'duplicate'>;
  get(ticketId: string): Promise<IssueLedgerEvent | null>;
  list(): Promise<IssueLedgerEvent[]>;
}

export type SecurityPhase = 'intent' | 'committed' | 'aborted';

export interface SecurityLogEvent {
  eventId: string;
  phase: SecurityPhase;
  type: string;
  playerId?: string;
  otherPlayerId?: string;
  entityId?: string;
  version?: number;
  state?: string;
  reason?: string;
  nameHmac?: string;
  ts: number;
}

export interface SecurityLog {
  append(event: SecurityLogEvent): Promise<'appended' | 'duplicate'>;
  list(): Promise<SecurityLogEvent[]>;
}

export interface SettlementLogEvent {
  eventId: string;
  digest: string;
  encryptedSummary: string;
  ts: number;
}

export interface SettlementLog {
  append(event: SettlementLogEvent): Promise<'appended' | 'duplicate'>;
  get(eventId: string): Promise<SettlementLogEvent | null>;
  list(): Promise<SettlementLogEvent[]>;
}

export interface ExternalAdapters {
  issueLedger: IssueLedger;
  securityLog: SecurityLog;
  settlementLog: SettlementLog;
}
