// HMAC-keyed rate counters and atomic daily counters.

import type { AppConfig, RateLimitRule } from '../config.ts';
import { dbFirst, dbRun } from '../db/client.ts';
import { dayKey } from '../protocol/board.ts';
import { hmacSha256Hex } from '../protocol/crypto.ts';
import type { D1Database } from '../types.ts';
import { ProblemError } from './problem.ts';

export async function subjectHmac(
  config: AppConfig,
  scope: string,
  bucket: string,
  subject: string,
): Promise<string> {
  return hmacSha256Hex(
    config.serverSecret,
    `lb:v1:subject:v${config.tombstoneKeyVersion}\n${scope}\n${bucket}\n${subject}`,
  );
}

export interface RateLimitSubject {
  kind: string;
  value: string;
}

export async function incrementCounter(
  db: D1Database,
  dayBucket: string,
  scope: string,
  subjectHmacHex: string,
  now: number,
): Promise<number> {
  const expiresAt = now + 48 * 3_600_000;
  await dbRun(
    db,
    `INSERT INTO rate_counters (day_bucket, scope, subject_hmac, count, expires_at)
     VALUES (?, ?, ?, 1, ?)
     ON CONFLICT(day_bucket, scope, subject_hmac)
     DO UPDATE SET count = rate_counters.count + 1, expires_at = excluded.expires_at`,
    dayBucket,
    scope,
    subjectHmacHex,
    expiresAt,
  );
  const row = await dbFirst<{ count: number }>(
    db,
    'SELECT count FROM rate_counters WHERE day_bucket = ? AND scope = ? AND subject_hmac = ?',
    dayBucket,
    scope,
    subjectHmacHex,
  );
  return row?.count ?? 1;
}

export async function checkRateLimit(
  db: D1Database,
  config: AppConfig,
  scope: string,
  subjects: RateLimitSubject[],
  now: number,
  options: { rule?: RateLimitRule } = {},
): Promise<void> {
  const rule = options.rule ?? config.rateLimits[scope];
  if (!rule) return;
  const windowMs = rule.windowSec * 1000;
  const bucket = Math.floor(now / windowMs);
  const windowEnd = (bucket + 1) * windowMs;
  const retryAfter = Math.max(1, Math.ceil((windowEnd - now) / 1000));
  for (const subject of subjects) {
    if (!subject.value) continue;
    const hmac = await subjectHmac(
      config,
      scope,
      String(bucket),
      `${subject.kind}:${subject.value}`,
    );
    const count = await incrementCounter(
      db,
      `win:${scope}:${bucket}`,
      scope,
      hmac,
      now,
    );
    if (count > rule.limit) {
      throw new ProblemError(429, 'rate_limited', { retryAfter });
    }
  }
}

export async function incrementDailyCounter(
  db: D1Database,
  config: AppConfig,
  scope: string,
  subject: string,
  now: number,
): Promise<number> {
  const day = dayKey(now);
  const hmac = await subjectHmac(config, scope, day, subject);
  return incrementCounter(db, day, scope, hmac, now);
}

export async function readDailyCounter(
  db: D1Database,
  config: AppConfig,
  scope: string,
  subject: string,
  now: number,
): Promise<number> {
  const day = dayKey(now);
  const hmac = await subjectHmac(config, scope, day, subject);
  const row = await dbFirst<{ count: number }>(
    db,
    'SELECT count FROM rate_counters WHERE day_bucket = ? AND scope = ? AND subject_hmac = ?',
    day,
    scope,
    hmac,
  );
  return row?.count ?? 0;
}

export async function pruneRateCounters(
  db: D1Database,
  now: number,
): Promise<void> {
  await dbRun(db, 'DELETE FROM rate_counters WHERE expires_at <= ?', now);
}
