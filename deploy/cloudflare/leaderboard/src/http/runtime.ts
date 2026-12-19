// Runtime dependency container shared by handlers.

import type { AppConfig } from '../config.ts';
import type { ExternalAdapters } from '../external/types.ts';
import type { TrustRuntime } from '../trust/manifest.ts';
import type { D1Database, R2Bucket } from '../types.ts';
import type { Clock, LogSink, RequestContext } from './context.ts';

export interface TurnstileVerifier {
  verify(token: string, ip: string): Promise<boolean>;
}

export interface PublicCacheEntry {
  value: unknown;
}

export interface PublicCache {
  get(key: string): unknown | undefined;
  set(key: string, value: unknown, ttlMs: number): void;
  clear(): void;
}

export class MemoryPublicCache implements PublicCache {
  private readonly store = new Map<
    string,
    { value: unknown; expiresAt: number }
  >();
  private readonly clock: Clock;
  private readonly maxEntries: number;
  constructor(clock: Clock, maxEntries = 256) {
    this.clock = clock;
    this.maxEntries = maxEntries;
  }
  get(key: string): unknown | undefined {
    const entry = this.store.get(key);
    if (!entry) return undefined;
    if (entry.expiresAt <= this.clock.now()) {
      this.store.delete(key);
      return undefined;
    }
    return entry.value;
  }
  set(key: string, value: unknown, ttlMs: number): void {
    if (this.store.size >= this.maxEntries) {
      const first = this.store.keys().next().value;
      if (first !== undefined) this.store.delete(first);
    }
    this.store.set(key, { value, expiresAt: this.clock.now() + ttlMs });
  }
  clear(): void {
    this.store.clear();
  }
}

export interface Deps {
  clock: Clock;
  logger: LogSink;
  turnstile?: TurnstileVerifier;
  cache?: PublicCache;
  /**
   * Optional adapter override for tests. When set, these replace the R2-backed
   * external adapters.
   */
  external?: Partial<ExternalAdapters>;
  /** Test-only hook invoked when integrity incidents are recorded. */
  onIntegrityIncident?: (kind: string) => void;
}

export interface AppRuntime {
  envex: Record<string, unknown>;
  config: AppConfig;
  db: D1Database;
  packs: R2Bucket;
  details: R2Bucket;
  archive: R2Bucket;
  external: ExternalAdapters;
  trustRuntime: TrustRuntime;
  deps: Deps;
  now: number;
  ctx: RequestContext;
}

export interface EffectiveFlags {
  registration: boolean;
  issue: boolean;
  submit: boolean;
  publicLeaderboard: boolean;
  readonly: boolean;
  incidentStopSubmit: boolean;
}

export const FLAG_KEYS = {
  readonly_mode: 'readonly_mode',
  enable_registration: 'enable_registration',
  enable_issue: 'enable_issue',
  enable_submit: 'enable_submit',
  enable_public_leaderboard: 'enable_public_leaderboard',
  incident_stop_submit: 'incident_stop_submit',
} as const;
