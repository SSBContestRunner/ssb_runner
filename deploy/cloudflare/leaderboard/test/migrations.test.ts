import assert from 'node:assert/strict';
import test from 'node:test';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import {
  applyMigrations,
  currentSchemaVersion,
  loadMigrations,
} from '../src/db/migrate.ts';
import { SqliteD1 } from './harness/sqlite-d1.ts';

test('empty database migrates to latest and re-apply is idempotent', async () => {
  const db = new SqliteD1();
  const migrations = loadMigrations();
  assert.ok(migrations.length >= 2);
  const first = await applyMigrations(db);
  assert.equal(first.from, 0);
  assert.equal(first.to, migrations[migrations.length - 1]?.version);
  assert.deepEqual(
    first.applied,
    migrations.map((m) => m.version),
  );
  const again = await applyMigrations(db);
  assert.equal(again.from, first.to);
  assert.equal(again.to, first.to);
  assert.equal(again.applied.length, 0);
  assert.equal(await currentSchemaVersion(db), first.to);
});

test('prior-version sample database upgrades to latest forward-only', async () => {
  const db = new SqliteD1();
  const firstOnly = await applyMigrations(db, { maxVersion: 1 });
  assert.equal(firstOnly.to, 1);
  assert.equal(await currentSchemaVersion(db), 1);
  // Existing data written on v1 survives the v2 migration.
  await dbRun(
    db,
    `INSERT INTO cache_epoch (id, epoch, updated_at) VALUES (1, 5, 1)
     ON CONFLICT(id) DO UPDATE SET epoch = 5`,
  );
  const upgrade = await applyMigrations(db);
  assert.equal(upgrade.from, 1);
  assert.equal(upgrade.to, loadMigrations().length);
  assert.deepEqual(upgrade.applied, [2]);
  const epoch = await dbFirst<{ epoch: number }>(
    db,
    'SELECT epoch FROM cache_epoch WHERE id = 1',
  );
  assert.equal(epoch?.epoch, 5);
});

test('schema covers required tables, enums, unique constraints and partial indexes', async () => {
  const db = new SqliteD1();
  await applyMigrations(db);
  const tables = await dbAll<{ name: string }>(
    db,
    `SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name`,
  );
  const names = new Set(tables.map((t) => t.name));
  for (const table of [
    'players',
    'deleted_callsigns',
    'seed_pool',
    'tickets',
    'runs',
    'submission_rejections',
    'player_board_scores',
    'player_quota_high_water',
    'daily_budget_high_water',
    'daily_budget_counters',
    'ledger_issued_packs',
    'ledger_issued_attempts',
    'rate_counters',
    'callsign_claims',
    'admin_audit',
    'admin_approvals',
    'settlement_outbox',
    'cache_epoch',
    'runtime_flags',
    'integrity_incidents',
    'security_log_repair',
    'seed_pool_batches',
  ]) {
    assert.ok(names.has(table), `missing table ${table}`);
  }
  const playerColumns = await dbAll<{ name: string }>(
    db,
    'PRAGMA table_info(players)',
  );
  const playerCols = new Set(playerColumns.map((c) => c.name));
  for (const col of [
    'public_id',
    'hide_callsign',
    'claim_only',
    'binding_version',
    'station_callsign',
    'name_norm',
    'callsign_verified',
    'callsign_changed_at',
    'token_hash',
    'token_expires_at',
    'token_version',
    'recovery_hash',
    'consent_version',
    'consented_at',
    'status',
    'delete_requested_at',
    'purge_after',
  ]) {
    assert.ok(playerCols.has(col), `players missing ${col}`);
  }
  const ticketColumns = await dbAll<{ name: string }>(
    db,
    'PRAGMA table_info(tickets)',
  );
  const ticketCols = new Set(ticketColumns.map((c) => c.name));
  for (const col of [
    'issue_attempt_id',
    'reserved_at',
    'quota_day',
    'reservation_expires_at',
    'ledger_confirmed_at',
    'consent_version',
    'malformed_attempts',
    'consumed_reason',
  ]) {
    assert.ok(ticketCols.has(col), `tickets missing ${col}`);
  }
  const indexes = await dbAll<{ name: string }>(
    db,
    `SELECT name FROM sqlite_master WHERE type = 'index'`,
  );
  const indexNames = new Set(indexes.map((i) => i.name));
  for (const index of [
    'tickets_one_open',
    'tickets_pack_unique',
    'runs_player_pack_ranked',
    'seed_pool_pack_unique',
    'player_board_rank_idx',
  ]) {
    assert.ok(indexNames.has(index), `missing index ${index}`);
  }
});

test('constraints reject invalid enum values and enforce uniqueness', async () => {
  const db = new SqliteD1();
  await applyMigrations(db);
  await assert.rejects(
    () =>
      dbRun(
        db,
        `INSERT INTO players (id, public_id, token_hash, token_expires_at, last_seen_at, recovery_hash, created_at, status)
         VALUES ('pl_x', 'pb_x', 'h', 1, 1, 'r', 1, 'hidden')`,
      ),
    /CHECK|constraint/i,
  );
  await dbRun(
    db,
    `INSERT INTO players (id, public_id, token_hash, token_expires_at, last_seen_at, recovery_hash, created_at)
     VALUES ('pl_1', 'pb_1', 'h1', 1, 1, 'r1', 1)`,
  );
  await assert.rejects(
    () =>
      dbRun(
        db,
        `INSERT INTO players (id, public_id, token_hash, token_expires_at, last_seen_at, recovery_hash, created_at)
         VALUES ('pl_2', 'pb_1', 'h2', 1, 1, 'r2', 1)`,
      ),
    /UNIQUE/i,
  );
  // Partial unique index permits multiple rejected runs for the same player/pack.
  const insertRun = (id: string, status: string) =>
    dbRun(
      db,
      `INSERT INTO runs (id, player_id, ticket_id, contest_id, mode_id, difficulty_id, duration_seconds,
        station_callsign, station_continent, accent_id, binding_version, leaderboard_eligible,
        initial_status, status, visibility, pack_hash, pack_length, max_score, content_version,
        ruleset_version, generator_version, seed_pool_version, manifest_version, board_key,
        submitted_at, payload_sha256)
       VALUES (?, 'pl_1', ?, 'CQ-WPX', 'run', 'standard', 1800, 'JA1ABC', 'AS', 'auto', 1, 1,
        ?, ?, 'public', 'pack1', 6, 84, '2026-12-15.v1', 1, 1, 1, 1, 'board1', 1, ?)`,
      id,
      `tkt_${id}`,
      status,
      status,
      `sha_${id}`,
    );
  await insertRun('r1', 'rejected');
  await insertRun('r2', 'rejected');
  await insertRun('r3', 'verified');
  await assert.rejects(() => insertRun('r4', 'quarantined'), /UNIQUE/i);
});

test('query plans use the leaderboard ranking and ticket indexes', async () => {
  const db = new SqliteD1();
  await applyMigrations(db);
  const plan = await dbAll<Record<string, unknown>>(
    db,
    `EXPLAIN QUERY PLAN
     SELECT pbs.player_id FROM player_board_scores pbs
     JOIN players p ON p.id = pbs.player_id
     WHERE pbs.board_key = ? AND pbs.window_key = ? AND pbs.run_count >= 3 AND p.status = 'active'
     ORDER BY pbs.board_total DESC, pbs.best_qso DESC, pbs.best_rate DESC, pbs.best_end ASC, pbs.best_run_id ASC
     LIMIT 20`,
    'board1',
    'all',
  );
  const planText = plan.map((row) => String(row.detail ?? '')).join('\n');
  assert.match(planText, /player_board_scores|player_board_rank_idx/i);
  const ticketPlan = await dbAll<Record<string, unknown>>(
    db,
    `EXPLAIN QUERY PLAN
     SELECT id FROM tickets WHERE player_id = ? AND issue_attempt_id = ?`,
    'pl_1',
    'abc',
  );
  const ticketPlanText = ticketPlan
    .map((row) => String(row.detail ?? ''))
    .join('\n');
  assert.match(
    ticketPlanText,
    /USING (INDEX|COVERING INDEX)|sqlite_autoindex/i,
  );
});
