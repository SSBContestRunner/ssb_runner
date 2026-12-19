// Scheduled maintenance: purge, outbox retries, security-log repair retries,
// quarantine SLA closure, detail expiry, rate counter cleanup and supply alerts.

import { closeUnresolvedQuarantine } from '../admin/queue.ts';
import { retryPendingOutbox } from '../domain/outbox.ts';
import { retrySecurityLogRepairs } from '../domain/securityLog.ts';
import { pruneRateCounters } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import {
  expireDetailObjects,
  type PurgeReport,
  runPurge,
} from '../lifecycle/purge.ts';
import { computeSupplyStatus } from '../tickets/supply.ts';

export interface ScheduledReport {
  purge: PurgeReport | null;
  outbox: { confirmed: number; pending: number; conflicts: number } | null;
  securityRepairs: number;
  closedUnresolved: number;
  detailsExpired: number;
  alerts: string[];
}

export async function runScheduledMaintenance(
  runtime: AppRuntime,
): Promise<ScheduledReport> {
  const report: ScheduledReport = {
    purge: null,
    outbox: null,
    securityRepairs: 0,
    closedUnresolved: 0,
    detailsExpired: 0,
    alerts: [],
  };
  try {
    report.purge = await runPurge(runtime);
  } catch {
    report.alerts.push('purge_job_failed');
  }
  try {
    report.outbox = await retryPendingOutbox(runtime);
  } catch {
    report.alerts.push('outbox_retry_failed');
  }
  try {
    report.securityRepairs = await retrySecurityLogRepairs(runtime);
  } catch {
    report.alerts.push('security_log_repair_failed');
  }
  try {
    report.closedUnresolved = await closeUnresolvedQuarantine(
      runtime.db,
      runtime.now,
    );
  } catch {
    report.alerts.push('quarantine_close_failed');
  }
  try {
    const details = await expireDetailObjects(runtime, runtime.now);
    report.detailsExpired = details.expired;
    if (details.failed > 0) report.alerts.push('detail_expiry_failed');
  } catch {
    report.alerts.push('detail_expiry_failed');
  }
  try {
    await pruneRateCounters(runtime.db, runtime.now);
  } catch {
    report.alerts.push('rate_prune_failed');
  }
  try {
    const supply = await computeSupplyStatus(
      runtime.db,
      runtime.now,
      runtime.config,
    );
    report.alerts.push(...supply.alerts);
  } catch {
    report.alerts.push('supply_status_failed');
  }
  return report;
}
