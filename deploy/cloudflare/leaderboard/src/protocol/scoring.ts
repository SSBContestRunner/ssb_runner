// Dedupe and verified scoring (Protocol v1 §4).

import { normalizeCallsign, normalizeExchange } from './callsign.ts';
import type { Pack, PackItem } from './pack.ts';
import { basePoints } from './pack.ts';

export interface ServedEvent {
  ordinal: number;
  atMs: number;
}

export interface AnswerEvent {
  ordinal: number;
  atMs: number;
  callsign: string;
  exchange: string;
}

export interface ScoreResult {
  verifiedScore: number;
  verifiedQsoCount: number;
  normalizedScore: number;
  correctBase: number;
  correctMultipliers: number;
  penalizedBase: number;
  penalizedCount: number;
  nilCount: number;
  maxScoreForServed: number;
  dedupedServedOrdinals: number[];
  dedupedAnswerOrdinals: number[];
}

export interface ScoreBound {
  ok: boolean;
  reason?: string;
  absoluteMax: number;
}

function sortedByOrdinal<T extends { ordinal: number }>(items: T[]): T[] {
  return [...items].sort((a, b) => a.ordinal - b.ordinal);
}

export function scoreSubmission(
  pack: Pack,
  stationContinent: string,
  served: ServedEvent[],
  answers: AnswerEvent[],
): ScoreResult {
  const items = pack.items;
  // Step 1: dedupe served by truth callsign, keeping first occurrence.
  const keptServedOrdinals: number[] = [];
  const seenTruth = new Set<string>();
  for (const event of sortedByOrdinal(served)) {
    const item: PackItem | undefined = items[event.ordinal];
    if (!item) continue;
    if (seenTruth.has(item.callsign)) continue;
    seenTruth.add(item.callsign);
    keptServedOrdinals.push(event.ordinal);
  }
  const keptServedSet = new Set(keptServedOrdinals);

  // Step 2: among kept served ordinals, dedupe answers by truth callsign.
  const keptAnswerOrdinals: number[] = [];
  const seenAnswerTruth = new Set<string>();
  const keptAnswers: AnswerEvent[] = [];
  for (const answer of sortedByOrdinal(answers)) {
    if (!keptServedSet.has(answer.ordinal)) continue;
    const item = items[answer.ordinal];
    if (!item) continue;
    if (seenAnswerTruth.has(item.callsign)) continue;
    seenAnswerTruth.add(item.callsign);
    keptAnswerOrdinals.push(answer.ordinal);
    keptAnswers.push(answer);
  }

  let correctBase = 0;
  let verifiedQsoCount = 0;
  let penalizedBase = 0;
  let penalizedCount = 0;
  let nilCount = 0;
  const correctPrefixes = new Set<string>();

  for (const answer of keptAnswers) {
    const item = items[answer.ordinal];
    if (!item) continue;
    const base = basePoints(stationContinent, item.continent);
    const normCallsign = normalizeCallsign(answer.callsign);
    const normExchange = normalizeExchange(answer.exchange, pack.contestId);
    if (!normCallsign.ok || !normExchange.ok) {
      // Structural validation rejects these earlier; treat as wrong callsign here.
      penalizedBase += base;
      penalizedCount += 1;
      continue;
    }
    if (normCallsign.normalized === item.callsign) {
      if (normExchange.normalized === item.exchange) {
        correctBase += base;
        verifiedQsoCount += 1;
        correctPrefixes.add(item.prefix);
      } else {
        nilCount += 1;
      }
    } else {
      penalizedBase += base;
      penalizedCount += 1;
    }
  }

  const correctMultipliers = correctPrefixes.size;
  const verifiedScore = Math.max(
    0,
    correctBase * correctMultipliers - 2 * penalizedBase,
  );
  const normalizedScore = verifiedScore / pack.maxScore;

  let servedBaseSum = 0;
  const servedPrefixes = new Set<string>();
  for (const ordinal of keptServedOrdinals) {
    const item = items[ordinal];
    if (!item) continue;
    servedBaseSum += basePoints(stationContinent, item.continent);
    servedPrefixes.add(item.prefix);
  }
  const maxScoreForServed = servedBaseSum * servedPrefixes.size;

  return {
    verifiedScore,
    verifiedQsoCount,
    normalizedScore,
    correctBase,
    correctMultipliers,
    penalizedBase,
    penalizedCount,
    nilCount,
    maxScoreForServed,
    dedupedServedOrdinals: keptServedOrdinals,
    dedupedAnswerOrdinals: keptAnswerOrdinals,
  };
}

/**
 * Service-side upper-bound sanity check (Protocol v1 §4, R10). Callers should pass the
 * same stationContinent asserted against the manifest; the absolute bound is derived
 * independently from the full pack and ticket station continent.
 */
export function checkScoreBounds(
  pack: Pack,
  stationContinent: string,
  result: ScoreResult,
): ScoreBound {
  let baseSum = 0;
  const prefixes = new Set<string>();
  for (const item of pack.items) {
    baseSum += basePoints(stationContinent, item.continent);
    prefixes.add(item.prefix);
  }
  const absoluteMax = baseSum * prefixes.size;
  if (result.verifiedScore > result.maxScoreForServed) {
    return { ok: false, reason: 'score_exceeds_served_bound', absoluteMax };
  }
  if (result.maxScoreForServed > pack.maxScore) {
    return { ok: false, reason: 'served_bound_exceeds_pack', absoluteMax };
  }
  if (result.verifiedScore > absoluteMax) {
    return { ok: false, reason: 'score_exceeds_absolute_bound', absoluteMax };
  }
  if (result.verifiedScore < 0) {
    return { ok: false, reason: 'negative_score', absoluteMax };
  }
  return { ok: true, absoluteMax };
}
