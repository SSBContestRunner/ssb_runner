// Minimal ambient Cloudflare bindings used by the leaderboard Worker. These mirror the
// subset of the Cloudflare runtime API that the Worker relies on so that the project
// type-checks without generated `worker-configuration.d.ts` files.

export interface D1Meta {
  duration?: number;
  changes?: number;
  last_row_id?: number;
  served_by?: string;
  [key: string]: unknown;
}

export interface D1Result<T = Record<string, unknown>> {
  results: T[];
  success: boolean;
  meta: D1Meta;
}

export interface D1PreparedStatement {
  bind(...values: unknown[]): D1PreparedStatement;
  first<T = Record<string, unknown>>(colName?: string): Promise<T | null>;
  all<T = Record<string, unknown>>(): Promise<D1Result<T>>;
  run<T = Record<string, unknown>>(): Promise<D1Result<T>>;
}

export interface D1Database {
  prepare(query: string): D1PreparedStatement;
  batch<T = Record<string, unknown>>(
    statements: D1PreparedStatement[],
  ): Promise<D1Result<T>[]>;
  exec(query: string): Promise<{ count: number; duration: number }>;
}

export interface R2Object {
  key: string;
  size: number;
  etag: string;
  customMetadata?: Record<string, string>;
  uploaded?: Date;
}

export interface R2ObjectBody extends R2Object {
  body: ReadableStream<Uint8Array>;
  arrayBuffer(): Promise<ArrayBuffer>;
  text(): Promise<string>;
}

export interface R2ListOptions {
  prefix?: string;
  limit?: number;
  cursor?: string;
  delimiter?: string;
  include?: string[];
}

export interface R2Objects {
  objects: R2Object[];
  truncated: boolean;
  cursor?: string;
  delimitedPrefixes?: string[];
}

export interface R2PutOptions {
  httpMetadata?: Record<string, string>;
  customMetadata?: Record<string, string>;
  onlyIf?: Record<string, unknown>;
}

export interface R2Bucket {
  head(key: string): Promise<R2Object | null>;
  get(key: string): Promise<R2ObjectBody | null>;
  put(
    key: string,
    value: ArrayBuffer | ArrayBufferView | string,
    options?: R2PutOptions,
  ): Promise<R2Object>;
  delete(keys: string | string[]): Promise<void>;
  list(options?: R2ListOptions): Promise<R2Objects>;
}

export interface ExecutionContext {
  waitUntil(promise: Promise<unknown>): void;
  passThroughOnException(): void;
}

export interface ScheduledEvent {
  scheduledTime: number;
  cron: string;
}

export interface LeaderboardEnv {
  LEADERBOARD_DB: D1Database;
  LEADERBOARD_PACKS: R2Bucket;
  LEADERBOARD_DETAILS: R2Bucket;
  LEADERBOARD_LEDGER: R2Bucket;
  LEADERBOARD_SECURITY_LOG: R2Bucket;
  LEADERBOARD_SETTLEMENT_LOG: R2Bucket;
  LEADERBOARD_ARCHIVE: R2Bucket;
  LB_SERVER_SECRET?: string;
  TURNSTILE_SECRET?: string;
  INGEST_TOKEN?: string;
  [key: string]: unknown;
}

export interface IngestEnv {
  LEADERBOARD_DB: D1Database;
  LEADERBOARD_PACKS: R2Bucket;
  INGEST_TOKEN?: string;
  [key: string]: unknown;
}

export type WorkerFetch = (
  request: Request,
  env: LeaderboardEnv,
  ctx?: ExecutionContext,
) => Promise<Response>;

export interface WorkerHandler {
  fetch: WorkerFetch;
  scheduled?: (
    event: ScheduledEvent,
    env: LeaderboardEnv,
    ctx?: ExecutionContext,
  ) => Promise<void>;
}
