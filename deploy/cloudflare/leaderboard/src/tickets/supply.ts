// Supply metrics, thresholds, daily budget computation and precheck_fail alerts.

import type { AppConfig } from '../config.ts';
import { dbAll, dbFirst } from '../db/client.ts';
import { readDailyCounter } from '../http/rateLimit.ts';
import { dayKey } from '../protocol/board.ts';
import { CONTINENTS, type Continent } from '../protocol/constants.ts';
import type { D1Database } from '../types.ts';

export interface ContinentSupply {
  continent: Continent;
  available: number;
  issued7d: number;
  avgDailyConsumption: number;
  remainingDays: number;
}

export interface BudgetPartitionStatus {
  partition: string;
  used: number;
  limit: number;
  remaining: number;
}

export interface BudgetStatus {
  dau: number;
  maxDaily: number;
  availableLimited: number;
  limit: number;
  used: number;
  remaining: number;
  partitions: BudgetPartitionStatus[];
  partitionCaps: Record<string, number>;
}

export interface SupplyThresholds {
  preparePool: boolean;
  alert: boolean;
  stopNewAccounts: boolean;
  oldAccountsOnly: boolean;
  stopNewTickets: boolean;
  readonly: boolean;
}

export interface SupplyStatus {
  now: number;
  continents: Record<string, ContinentSupply>;
  globalAvailable: number;
  globalRemainingDays: number;
  thresholds: SupplyThresholds;
  budget: BudgetStatus;
  alerts: string[];
  precheckFailCount: number;
}

const DAY_MS = 86_400_000;
const WEEK_MS = 7 * DAY_MS;

export function thresholdsFor(remainingDays: number): SupplyThresholds {
  return {
    preparePool: remainingDays < 60,
    alert: remainingDays < 45,
    stopNewAccounts: remainingDays < 15,
    oldAccountsOnly: remainingDays < 7,
    stopNewTickets: remainingDays < 3,
    readonly: remainingDays < 3,
  };
}

export async function computeSupplyStatus(
  db: D1Database,
  now: number,
  config: AppConfig,
): Promise<SupplyStatus> {
  const v = config.versions;
  const versionsWhere =
    'contest_id = ? AND mode_id = ? AND difficulty_id = ? AND ruleset_version = ? AND content_version = ? AND generator_version = ? AND seed_pool_version = ?';
  const versionParams = [
    v.contestId,
    v.modeId,
    v.difficultyId,
    v.rulesetVersion,
    v.contentVersion,
    v.generatorVersion,
    v.seedPoolVersion,
  ];
  const availRows = await dbAll<{ station_continent: string; cnt: number }>(
    db,
    `SELECT station_continent, COUNT(*) AS cnt FROM seed_pool
     WHERE status = 'available' AND ${versionsWhere}
     GROUP BY station_continent`,
    ...versionParams,
  );
  const availByContinent = new Map<string, number>();
  for (const row of availRows)
    availByContinent.set(row.station_continent, row.cnt);

  const consumedRows = await dbAll<{ station_continent: string; cnt: number }>(
    db,
    `SELECT station_continent, COUNT(*) AS cnt FROM tickets
     WHERE reserved_at >= ? AND contest_id = ? AND mode_id = ? AND difficulty_id = ?
       AND ruleset_version = ? AND content_version = ? AND generator_version = ? AND seed_pool_version = ?
     GROUP BY station_continent`,
    now - WEEK_MS,
    ...versionParams,
  );
  const consumedByContinent = new Map<string, number>();
  for (const row of consumedRows) {
    consumedByContinent.set(row.station_continent, row.cnt);
  }

  const continents: Record<string, ContinentSupply> = {};
  let globalAvailable = 0;
  let globalIssued7d = 0;
  for (const continent of CONTINENTS) {
    const available = availByContinent.get(continent) ?? 0;
    const issued7d = consumedByContinent.get(continent) ?? 0;
    const hasHistory = issued7d > 0;
    const avgDaily = hasHistory
      ? issued7d / 7
      : config.supplyDefaultDailyConsumption;
    const divisor = hasHistory
      ? Math.max(avgDaily, 1)
      : config.supplyDefaultDailyConsumption;
    const remainingDays = available / divisor;
    continents[continent] = {
      continent,
      available,
      issued7d,
      avgDailyConsumption: avgDaily,
      remainingDays,
    };
    globalAvailable += available;
    globalIssued7d += issued7d;
  }
  const globalAvg =
    globalIssued7d > 0
      ? globalIssued7d / 7
      : config.supplyDefaultDailyConsumption;
  const globalDivisor =
    globalIssued7d > 0
      ? Math.max(globalAvg, 1)
      : config.supplyDefaultDailyConsumption;
  const globalRemainingDays = globalAvailable / globalDivisor;

  const today = dayKey(now);
  const maxDaily = config.budgetDau * 3;
  const availableLimited = Math.floor(
    globalAvailable / config.availableReserveDivisor,
  );
  const limit = Math.max(0, Math.min(maxDaily, availableLimited));
  const counters = await dbAll<{ partition: string; count: number }>(
    db,
    `SELECT partition, count FROM daily_budget_counters
     WHERE utc_day = ? AND scope = 'issue'`,
    today,
  );
  const high = await dbAll<{ partition: string; count: number }>(
    db,
    `SELECT partition, count FROM daily_budget_high_water
     WHERE utc_day = ? AND scope = 'issue'`,
    today,
  );
  const usedMap = new Map<string, number>();
  for (const row of counters) usedMap.set(row.partition, row.count);
  for (const row of high) {
    usedMap.set(
      row.partition,
      Math.max(usedMap.get(row.partition) ?? 0, row.count),
    );
  }
  const globalUsed = usedMap.get('global') ?? 0;
  const partitions: BudgetPartitionStatus[] = ['new', 'old', 'whitelist'].map(
    (partition) => {
      const cap = config.budgetPartitionCaps[partition];
      const partitionLimit = cap !== undefined ? Math.min(limit, cap) : limit;
      const used = usedMap.get(partition) ?? 0;
      return {
        partition,
        used,
        limit: partitionLimit,
        remaining: Math.max(0, partitionLimit - used),
      };
    },
  );
  const budget: BudgetStatus = {
    dau: config.budgetDau,
    maxDaily,
    availableLimited,
    limit,
    used: globalUsed,
    remaining: Math.max(0, limit - globalUsed),
    partitions,
    partitionCaps: config.budgetPartitionCaps,
  };

  // Top-level thresholds reflect the global pool; per-continent gating is evaluated
  // against that continent's remaining days in supplyGateForContinent.
  const thresholds = thresholdsFor(globalRemainingDays);
  const alerts: string[] = [];
  if (thresholds.preparePool) alerts.push('supply_prepare_pool');
  if (thresholds.alert) alerts.push('supply_alert');
  if (thresholds.stopNewAccounts) alerts.push('supply_stop_new_accounts');
  if (thresholds.oldAccountsOnly) alerts.push('supply_old_accounts_only');
  if (thresholds.stopNewTickets) alerts.push('supply_stop_new_tickets');
  if (globalAvailable === 0) alerts.push('pool_empty');
  if (budget.used >= budget.limit && budget.limit > 0) {
    alerts.push('issue_budget_exhausted');
  }
  const precheckFailCount = await readDailyCounter(
    db,
    config,
    'precheck_fail',
    'all',
    now,
  ).catch(() => 0);
  if (precheckFailCount > 0) alerts.push('precheck_fail_observed');

  return {
    now,
    continents,
    globalAvailable,
    globalRemainingDays,
    thresholds,
    budget,
    alerts,
    precheckFailCount,
  };
}

export interface ContinentGate {
  frozen: boolean;
  stopNewAccounts: boolean;
  alerts: string[];
}

export function supplyGateForContinent(
  status: SupplyStatus,
  continent: string,
): ContinentGate {
  const continentSupply = status.continents[continent];
  const continentRemaining = continentSupply
    ? continentSupply.remainingDays
    : 0;
  const effectiveRemaining = Math.min(
    status.globalRemainingDays,
    continentRemaining,
  );
  const thresholds = thresholdsFor(effectiveRemaining);
  return {
    frozen: thresholds.stopNewTickets || thresholds.readonly,
    stopNewAccounts: thresholds.stopNewAccounts,
    alerts: status.alerts,
  };
}

export async function getTodaysIssueBudgetUsage(
  db: D1Database,
  now: number,
): Promise<{ global: number; byPartition: Record<string, number> }> {
  const today = dayKey(now);
  const rows = await dbAll<{ partition: string; count: number }>(
    db,
    `SELECT partition, MAX(count) AS count FROM (
       SELECT partition, count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'issue'
       UNION ALL
       SELECT partition, count FROM daily_budget_high_water WHERE utc_day = ? AND scope = 'issue'
     ) GROUP BY partition`,
    today,
    today,
  );
  const byPartition: Record<string, number> = {};
  for (const row of rows) byPartition[row.partition] = row.count;
  return {
    global: byPartition.global ?? 0,
    byPartition,
  };
}

export async function getPrecheckFailCount(
  db: D1Database,
  config: AppConfig,
  now: number,
): Promise<number> {
  return readDailyCounter(db, config, 'precheck_fail', 'all', now);
}

export async function getAvailableCountForContinent(
  db: D1Database,
  config: AppConfig,
  continent: string,
): Promise<number> {
  const v = config.versions;
  const row = await dbFirst<{ cnt: number }>(
    db,
    `SELECT COUNT(*) AS cnt FROM seed_pool
     WHERE status = 'available' AND station_continent = ?
       AND contest_id = ? AND mode_id = ? AND difficulty_id = ? AND ruleset_version = ?
       AND content_version = ? AND generator_version = ? AND seed_pool_version = ?`,
    continent,
    v.contestId,
    v.modeId,
    v.difficultyId,
    v.rulesetVersion,
    v.contentVersion,
    v.generatorVersion,
    v.seedPoolVersion,
  );
  return row?.cnt ?? 0;
}
