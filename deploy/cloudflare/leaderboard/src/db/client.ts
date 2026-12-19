// Thin D1 helpers. Statements carry their own conditions; batch atomicity is provided
// by D1. Never branch on `changes()` between statements inside a batch.

import type { D1Database, D1PreparedStatement, D1Result } from '../types.ts';

export interface SqlStatement {
  sql: string;
  params: unknown[];
}

export function stmt(sql: string, ...params: unknown[]): SqlStatement {
  return { sql, params };
}

function bindStatement(
  db: D1Database,
  statement: SqlStatement,
): D1PreparedStatement {
  const prepared = db.prepare(statement.sql);
  return statement.params.length > 0
    ? prepared.bind(...statement.params)
    : prepared;
}

export async function dbFirst<T = Record<string, unknown>>(
  db: D1Database,
  sql: string,
  ...params: unknown[]
): Promise<T | null> {
  return (await bindStatement(db, { sql, params }).first<T>()) ?? null;
}

export async function dbAll<T = Record<string, unknown>>(
  db: D1Database,
  sql: string,
  ...params: unknown[]
): Promise<T[]> {
  const result = await bindStatement(db, { sql, params }).all<T>();
  return result.results;
}

export async function dbRun(
  db: D1Database,
  sql: string,
  ...params: unknown[]
): Promise<D1Result> {
  return bindStatement(db, { sql, params }).run();
}

export async function dbBatch(
  db: D1Database,
  statements: SqlStatement[],
): Promise<D1Result[]> {
  if (statements.length === 0) return [];
  const prepared = statements.map((statement) => bindStatement(db, statement));
  return db.batch(prepared);
}

export function changesOf(result: D1Result | undefined): number {
  if (!result) return 0;
  const changes = result.meta?.changes;
  return typeof changes === 'number' ? changes : 0;
}

export function isUniqueConstraintError(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /UNIQUE constraint failed|SQLITE_CONSTRAINT_UNIQUE|PRIMARY KEY/i.test(
    message,
  );
}

export function isConstraintError(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /constraint failed|SQLITE_CONSTRAINT/i.test(message);
}
