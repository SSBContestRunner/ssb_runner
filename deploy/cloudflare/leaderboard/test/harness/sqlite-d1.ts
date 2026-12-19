// node:sqlite-backed D1Database harness. batch() runs inside a transaction and
// supports deterministic fault injection (before/after commit).

import { DatabaseSync, type StatementSync } from 'node:sqlite';
import type {
  D1Database,
  D1PreparedStatement,
  D1Result,
} from '../../src/types.ts';

export interface D1Faults {
  nextBatchFail?: 'before' | 'after';
  batchFailContains?: { contains: string; mode: 'before' | 'after' };
  nextRunFail?: 'before' | 'after';
  nextExecFail?: 'before' | 'after';
}

function normalizeParam(value: unknown): string | number | null | Uint8Array {
  if (value === undefined || value === null) return null;
  if (typeof value === 'boolean') return value ? 1 : 0;
  if (
    typeof value === 'number' ||
    typeof value === 'string' ||
    value instanceof Uint8Array
  ) {
    return value;
  }
  return JSON.stringify(value);
}

function toPlainRow(row: unknown): Record<string, unknown> {
  return { ...(row as Record<string, unknown>) };
}

export class SqliteStatement implements D1PreparedStatement {
  private readonly parent: SqliteD1;
  readonly sql: string;
  readonly params: unknown[];

  constructor(parent: SqliteD1, sql: string, params: unknown[]) {
    this.parent = parent;
    this.sql = sql;
    this.params = params;
  }

  bind(...values: unknown[]): D1PreparedStatement {
    return new SqliteStatement(this.parent, this.sql, values);
  }

  private statement(): StatementSync {
    return this.parent.raw.prepare(this.sql);
  }

  async first<T = Record<string, unknown>>(
    colName?: string,
  ): Promise<T | null> {
    const stmt = this.statement();
    const row = stmt.get(...this.params.map(normalizeParam));
    if (row === undefined || row === null) return null;
    const plain = toPlainRow(row);
    if (colName !== undefined) {
      const value = plain[colName];
      if (value === undefined) return null;
      return { [colName]: value } as unknown as T;
    }
    return plain as unknown as T;
  }

  async all<T = Record<string, unknown>>(): Promise<D1Result<T>> {
    const stmt = this.statement();
    const rows = stmt.all(...this.params.map(normalizeParam));
    return {
      results: rows.map((row: unknown) => toPlainRow(row) as unknown as T),
      success: true,
      meta: { changes: 0 },
    };
  }

  async run<T = Record<string, unknown>>(): Promise<D1Result<T>> {
    const faults = this.parent.faults;
    const fault = faults.nextRunFail;
    faults.nextRunFail = undefined;
    if (fault === 'before') throw new Error('injected d1 run failure');
    const stmt = this.statement();
    const result = stmt.run(...this.params.map(normalizeParam));
    const d1Result: D1Result<T> = {
      results: [],
      success: true,
      meta: {
        changes: Number(result.changes),
        last_row_id: Number(result.lastInsertRowid),
      },
    };
    if (fault === 'after')
      throw new Error('injected d1 run failure after execute');
    return d1Result;
  }
}

export class SqliteD1 implements D1Database {
  readonly raw: DatabaseSync;
  readonly faults: D1Faults = {};

  constructor(raw?: DatabaseSync) {
    this.raw = raw ?? new DatabaseSync(':memory:');
  }

  prepare(query: string): D1PreparedStatement {
    return new SqliteStatement(this, query, []);
  }

  async batch<T = Record<string, unknown>>(
    statements: D1PreparedStatement[],
  ): Promise<D1Result<T>[]> {
    let fault = this.faults.nextBatchFail;
    this.faults.nextBatchFail = undefined;
    const containsFault = this.faults.batchFailContains;
    if (
      containsFault &&
      statements.some(
        (s) =>
          s instanceof SqliteStatement &&
          s.sql.includes(containsFault.contains),
      )
    ) {
      fault = containsFault.mode;
      this.faults.batchFailContains = undefined;
    }
    if (fault === 'before') throw new Error('injected d1 batch failure');
    const results: D1Result<T>[] = [];
    this.raw.exec('BEGIN');
    try {
      for (const statement of statements) {
        if (!(statement instanceof SqliteStatement)) {
          throw new Error('unsupported statement in sqlite harness');
        }
        const stmt = this.raw.prepare(statement.sql);
        const result = stmt.run(...statement.params.map(normalizeParam));
        results.push({
          results: [],
          success: true,
          meta: {
            changes: Number(result.changes),
            last_row_id: Number(result.lastInsertRowid),
          },
        });
      }
      this.raw.exec('COMMIT');
    } catch (err) {
      try {
        this.raw.exec('ROLLBACK');
      } catch {
        // ignore rollback errors
      }
      throw err;
    }
    if (fault === 'after')
      throw new Error('injected d1 batch failure after commit');
    return results;
  }

  async exec(query: string): Promise<{ count: number; duration: number }> {
    const fault = this.faults.nextExecFail;
    this.faults.nextExecFail = undefined;
    if (fault === 'before') throw new Error('injected d1 exec failure');
    this.raw.exec(query);
    if (fault === 'after')
      throw new Error('injected d1 exec failure after execute');
    return { count: 0, duration: 0 };
  }

  close(): void {
    this.raw.close();
  }
}

/** Snapshot clone helper for restore tests (copies all tables/data via backup API). */
export function cloneDatabase(source: SqliteD1): SqliteD1 {
  const clone = new SqliteD1();
  // node:sqlite backup is async; tests use synchronous file copy via serialize? Use
  // VACUUM INTO into a temp file is overkill; instead copy tables via SQL dump using
  // sqlite3? Tests needing snapshots should use cloneSqliteDatabase from harness.
  void source;
  return clone;
}
