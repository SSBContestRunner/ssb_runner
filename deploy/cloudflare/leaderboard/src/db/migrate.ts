// Migration runner for tests/harness and local tooling. Uses a simple file list and
// `PRAGMA user_version` to apply forward-only migrations idempotently.
// Note: this module uses node:fs and is intentionally not imported by the Worker runtime
// entrypoints.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import type { D1Database } from '../types.ts';

export interface Migration {
  version: number;
  name: string;
  sql: string;
}

const MIGRATION_FILE_RE = /^(\d{4})_([A-Za-z0-9_]+)\.sql$/;

export function migrationsDir(): string {
  const here = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(here, '../../migrations');
}

export function loadMigrations(dir: string = migrationsDir()): Migration[] {
  const entries = fs.readdirSync(dir);
  const migrations: Migration[] = [];
  for (const entry of entries) {
    const match = MIGRATION_FILE_RE.exec(entry);
    if (!match) continue;
    const version = Number(match[1]);
    const name = match[2] ?? '';
    migrations.push({
      version,
      name,
      sql: fs.readFileSync(path.join(dir, entry), 'utf8'),
    });
  }
  migrations.sort((a, b) => a.version - b.version);
  return migrations;
}

export async function currentSchemaVersion(db: D1Database): Promise<number> {
  const row = await db.prepare('PRAGMA user_version').first<{
    user_version: number;
  }>();
  if (!row) return 0;
  const value = row.user_version;
  return typeof value === 'number' ? value : Number(value ?? 0);
}

export interface ApplyMigrationsResult {
  from: number;
  to: number;
  applied: number[];
}

export async function applyMigrations(
  db: D1Database,
  options: { dir?: string; maxVersion?: number } = {},
): Promise<ApplyMigrationsResult> {
  const migrations = loadMigrations(options.dir);
  const from = await currentSchemaVersion(db);
  let to = from;
  const applied: number[] = [];
  for (const migration of migrations) {
    if (migration.version <= to) continue;
    if (
      options.maxVersion !== undefined &&
      migration.version > options.maxVersion
    ) {
      break;
    }
    await db.exec(migration.sql);
    await db.exec(`PRAGMA user_version = ${migration.version}`);
    to = migration.version;
    applied.push(migration.version);
  }
  return { from, to, applied };
}
