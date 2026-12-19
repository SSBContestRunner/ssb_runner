// Board key and window key construction (Protocol v1 §7).

import { DOMAIN_BOARD } from './constants.ts';
import { sha256Hex } from './crypto.ts';
import { domainBytes } from './lbc1.ts';

export interface BoardInputs {
  contestId: string;
  modeId: string;
  difficultyId: string;
  durationBucket: string;
  rulesetVersion: number;
  contentVersion: string;
  generatorVersion: number;
  seedPoolVersion: number;
}

export async function computeBoardKey(inputs: BoardInputs): Promise<string> {
  const map = {
    contestId: inputs.contestId,
    modeId: inputs.modeId,
    difficultyId: inputs.difficultyId,
    durationBucket: inputs.durationBucket,
    rulesetVersion: inputs.rulesetVersion,
    contentVersion: inputs.contentVersion,
    generatorVersion: inputs.generatorVersion,
    seedPoolVersion: inputs.seedPoolVersion,
  };
  return `lb1:${await sha256Hex(domainBytes(DOMAIN_BOARD, map))}`;
}

function isoWeekParts(ms: number): { year: number; week: number } {
  const date = new Date(ms);
  const utc = new Date(
    Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()),
  );
  // ISO weekday: Monday=1 .. Sunday=7.
  const dayNum = utc.getUTCDay() === 0 ? 7 : utc.getUTCDay();
  utc.setUTCDate(utc.getUTCDate() + 4 - dayNum);
  const isoYear = utc.getUTCFullYear();
  const yearStart = Date.UTC(isoYear, 0, 1);
  const week = Math.ceil(((utc.getTime() - yearStart) / 86_400_000 + 1) / 7);
  return { year: isoYear, week };
}

export function weekWindowKey(endedAtMs: number): string {
  const { year, week } = isoWeekParts(endedAtMs);
  return `week:${String(year).padStart(4, '0')}-W${String(week).padStart(2, '0')}`;
}

export function monthWindowKey(endedAtMs: number): string {
  const date = new Date(endedAtMs);
  return `month:${String(date.getUTCFullYear()).padStart(4, '0')}-${String(
    date.getUTCMonth() + 1,
  ).padStart(2, '0')}`;
}

export function windowKeysForEndedAt(endedAtMs: number): {
  all: string;
  week: string;
  month: string;
} {
  return {
    all: 'all',
    week: weekWindowKey(endedAtMs),
    month: monthWindowKey(endedAtMs),
  };
}

export const WEEK_WINDOW_RE = /^week:(\d{4})-W(\d{2})$/;
export const MONTH_WINDOW_RE = /^month:(\d{4})-(\d{2})$/;

export function isValidWindowKey(key: string): boolean {
  if (key === 'all') return true;
  const weekMatch = WEEK_WINDOW_RE.exec(key);
  if (weekMatch) {
    const week = Number(weekMatch[2]);
    return week >= 1 && week <= 53;
  }
  const monthMatch = MONTH_WINDOW_RE.exec(key);
  if (monthMatch) {
    const month = Number(monthMatch[2]);
    return month >= 1 && month <= 12;
  }
  return false;
}

/** Returns [startMs, endExclusiveMs) for a window key; 'all' has no bounds. */
export function windowBounds(
  key: string,
): { startMs: number; endMs: number } | null {
  if (key === 'all') return null;
  const weekMatch = WEEK_WINDOW_RE.exec(key);
  if (weekMatch) {
    const year = Number(weekMatch[1]);
    const week = Number(weekMatch[2]);
    // ISO week 1 contains January 4th. Find Monday of week 1.
    const jan4 = Date.UTC(year, 0, 4);
    const jan4Day = new Date(jan4).getUTCDay();
    const jan4IsoDay = jan4Day === 0 ? 7 : jan4Day;
    const week1Monday = jan4 - (jan4IsoDay - 1) * 86_400_000;
    const startMs = week1Monday + (week - 1) * 7 * 86_400_000;
    return { startMs, endMs: startMs + 7 * 86_400_000 };
  }
  const monthMatch = MONTH_WINDOW_RE.exec(key);
  if (monthMatch) {
    const year = Number(monthMatch[1]);
    const month = Number(monthMatch[2]);
    const startMs = Date.UTC(year, month - 1, 1);
    const endMs = Date.UTC(year, month, 1);
    return { startMs, endMs };
  }
  return null;
}

export function dayKey(ms: number): string {
  const date = new Date(ms);
  return `${String(date.getUTCFullYear()).padStart(4, '0')}-${String(
    date.getUTCMonth() + 1,
  ).padStart(2, '0')}-${String(date.getUTCDate()).padStart(2, '0')}`;
}

export function startOfUtcDay(ms: number): number {
  const date = new Date(ms);
  return Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
}

export function nextUtcMidnight(ms: number): number {
  return startOfUtcDay(ms) + 86_400_000;
}
