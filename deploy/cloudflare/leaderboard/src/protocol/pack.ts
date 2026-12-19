// Full pack (packMap) LBP1 binary codec and canonical packHash (Protocol v1 §2.3).

import { normalizeCallsign, normalizeExchange } from './callsign.ts';
import type { Continent } from './constants.ts';
import {
  CONTINENTS,
  DOMAIN_PACK,
  HEX32_RE,
  LBP1_MAGIC,
  PACK_FORMAT,
} from './constants.ts';
import { asciiBytes, concatBytes, sha256Hex, utf8Encode } from './crypto.ts';
import type { LbcMap, LbcValue } from './lbc1.ts';
import {
  domainBytes,
  isLbcMap,
  LbcError,
  lbc1Decode,
  lbc1Encode,
} from './lbc1.ts';

export interface PackItem {
  ordinal: number;
  callsign: string;
  exchange: string;
  prefix: string;
  continent: Continent;
  minServeMs: number;
  minAnswerMs: number;
}

export interface Pack {
  packFormat: string;
  contestId: string;
  modeId: string;
  difficultyId: string;
  durationSeconds: number;
  rulesetVersion: number;
  contentVersion: string;
  generatorVersion: number;
  seedPoolVersion: number;
  stationContinent: Continent;
  variantNonce: string;
  packLength: number;
  maxScore: number;
  items: PackItem[];
}

export type PackDecodeResult =
  | { ok: true; pack: Pack }
  | { ok: false; reason: string };

const PACK_KEYS = new Set([
  'packFormat',
  'contestId',
  'modeId',
  'difficultyId',
  'durationSeconds',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
  'stationContinent',
  'variantNonce',
  'packLength',
  'maxScore',
  'items',
]);

const ITEM_KEYS = new Set([
  'ordinal',
  'callsign',
  'exchange',
  'prefix',
  'continent',
  'minServeMs',
  'minAnswerMs',
]);

export function isContinent(value: unknown): value is Continent {
  return (
    typeof value === 'string' &&
    (CONTINENTS as readonly string[]).includes(value)
  );
}

export function basePoints(
  stationContinent: string,
  itemContinent: string,
): number {
  return itemContinent === stationContinent ? 1 : 3;
}

export function computeMaxScore(
  packMap: Pick<Pack, 'stationContinent' | 'items'>,
): number {
  let baseSum = 0;
  const prefixes = new Set<string>();
  for (const item of packMap.items) {
    baseSum += basePoints(packMap.stationContinent, item.continent);
    prefixes.add(item.prefix);
  }
  return baseSum * prefixes.size;
}

export function packToMap(pack: Pack): LbcMap {
  return {
    packFormat: pack.packFormat,
    contestId: pack.contestId,
    modeId: pack.modeId,
    difficultyId: pack.difficultyId,
    durationSeconds: pack.durationSeconds,
    rulesetVersion: pack.rulesetVersion,
    contentVersion: pack.contentVersion,
    generatorVersion: pack.generatorVersion,
    seedPoolVersion: pack.seedPoolVersion,
    stationContinent: pack.stationContinent,
    variantNonce: pack.variantNonce,
    packLength: pack.packLength,
    maxScore: pack.maxScore,
    items: pack.items.map((item) => ({
      ordinal: item.ordinal,
      callsign: item.callsign,
      exchange: item.exchange,
      prefix: item.prefix,
      continent: item.continent,
      minServeMs: item.minServeMs,
      minAnswerMs: item.minAnswerMs,
    })),
  };
}

export function encodePack(pack: Pack): Uint8Array {
  return concatBytes(asciiBytes(LBP1_MAGIC), lbc1Encode(packToMap(pack)));
}

export async function packHashOf(pack: Pack): Promise<string> {
  return sha256Hex(domainBytes(DOMAIN_PACK, packToMap(pack)));
}

export async function packObjectKeyOf(packBytes: Uint8Array): Promise<string> {
  return `packs/sha256/${await sha256Hex(packBytes)}`;
}

function isInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value);
}

function readStringField(
  map: LbcMap,
  key: string,
): { ok: true; value: string } | { ok: false; reason: string } {
  const value = map[key];
  if (typeof value !== 'string') return { ok: false, reason: `field ${key}` };
  return { ok: true, value };
}

function readIntField(
  map: LbcMap,
  key: string,
): { ok: true; value: number } | { ok: false; reason: string } {
  const value = map[key];
  if (!isInt(value)) return { ok: false, reason: `field ${key}` };
  return { ok: true, value };
}

/** Validates and converts a decoded LBC1 map into a strict Pack. */
export function packFromValue(value: LbcValue): PackDecodeResult {
  if (!isLbcMap(value)) return { ok: false, reason: 'pack must be a map' };
  for (const key of Object.keys(value)) {
    if (!PACK_KEYS.has(key))
      return { ok: false, reason: `unknown field ${key}` };
  }
  for (const key of PACK_KEYS) {
    if (!(key in value)) return { ok: false, reason: `missing field ${key}` };
  }
  const packFormat = readStringField(value, 'packFormat');
  if (!packFormat.ok || packFormat.value !== PACK_FORMAT) {
    return { ok: false, reason: 'packFormat' };
  }
  const stringFields: Array<
    keyof Pick<
      Pack,
      | 'contestId'
      | 'modeId'
      | 'difficultyId'
      | 'contentVersion'
      | 'variantNonce'
    >
  > = ['contestId', 'modeId', 'difficultyId', 'contentVersion', 'variantNonce'];
  const strings: Record<string, string> = {};
  for (const field of stringFields) {
    const parsed = readStringField(value, field);
    if (!parsed.ok) return { ok: false, reason: parsed.reason };
    strings[field] = parsed.value;
  }
  if (strings.contestId !== 'CQ-WPX') return { ok: false, reason: 'contestId' };
  const variantNonce = strings.variantNonce ?? '';
  if (!HEX32_RE.test(variantNonce)) {
    return { ok: false, reason: 'variantNonce' };
  }
  const stationContinentValue = value.stationContinent;
  if (!isContinent(stationContinentValue)) {
    return { ok: false, reason: 'stationContinent' };
  }
  const intFields: Array<
    keyof Pick<
      Pack,
      | 'durationSeconds'
      | 'rulesetVersion'
      | 'generatorVersion'
      | 'seedPoolVersion'
      | 'packLength'
      | 'maxScore'
    >
  > = [
    'durationSeconds',
    'rulesetVersion',
    'generatorVersion',
    'seedPoolVersion',
    'packLength',
    'maxScore',
  ];
  const ints: Record<string, number> = {};
  for (const field of intFields) {
    const parsed = readIntField(value, field);
    if (!parsed.ok) return { ok: false, reason: parsed.reason };
    ints[field] = parsed.value;
  }
  const rawItems = value.items;
  if (!Array.isArray(rawItems)) return { ok: false, reason: 'items' };
  const packLength = ints.packLength ?? -1;
  if (rawItems.length !== packLength) {
    return { ok: false, reason: 'packLength mismatch' };
  }
  if (packLength < 1 || packLength > 1000) {
    return { ok: false, reason: 'packLength range' };
  }
  const items: PackItem[] = [];
  for (let i = 0; i < rawItems.length; i += 1) {
    const rawItem = rawItems[i];
    if (rawItem === undefined || !isLbcMap(rawItem)) {
      return { ok: false, reason: 'item map' };
    }
    for (const key of Object.keys(rawItem)) {
      if (!ITEM_KEYS.has(key)) {
        return { ok: false, reason: `unknown item field ${key}` };
      }
    }
    for (const key of ITEM_KEYS) {
      if (!(key in rawItem))
        return { ok: false, reason: `missing item ${key}` };
    }
    const ordinal = readIntField(rawItem, 'ordinal');
    if (!ordinal.ok || ordinal.value !== i) {
      return { ok: false, reason: 'item ordinal' };
    }
    const callsign = readStringField(rawItem, 'callsign');
    if (!callsign.ok) return { ok: false, reason: 'item callsign' };
    const exchange = readStringField(rawItem, 'exchange');
    if (!exchange.ok) return { ok: false, reason: 'item exchange' };
    const prefix = readStringField(rawItem, 'prefix');
    if (!prefix.ok || prefix.value.length === 0) {
      return { ok: false, reason: 'item prefix' };
    }
    const itemContinent = rawItem.continent;
    if (!isContinent(itemContinent)) {
      return { ok: false, reason: 'item continent' };
    }
    const minServeMs = readIntField(rawItem, 'minServeMs');
    const minAnswerMs = readIntField(rawItem, 'minAnswerMs');
    if (!minServeMs.ok || !minAnswerMs.ok) {
      return { ok: false, reason: 'item timing' };
    }
    if (
      minAnswerMs.value < 0 ||
      minAnswerMs.value >= minServeMs.value ||
      minServeMs.value > 600_000
    ) {
      return { ok: false, reason: 'item timing invariants' };
    }
    const normCallsign = normalizeCallsign(callsign.value);
    if (!normCallsign.ok || normCallsign.normalized !== callsign.value) {
      return { ok: false, reason: 'item callsign not normalized' };
    }
    const normExchange = normalizeExchange(exchange.value, 'CQ-WPX');
    if (!normExchange.ok || normExchange.normalized !== exchange.value) {
      return { ok: false, reason: 'item exchange not normalized' };
    }
    items.push({
      ordinal: ordinal.value,
      callsign: callsign.value,
      exchange: exchange.value,
      prefix: prefix.value,
      continent: itemContinent,
      minServeMs: minServeMs.value,
      minAnswerMs: minAnswerMs.value,
    });
  }
  const pack: Pack = {
    packFormat: PACK_FORMAT,
    contestId: strings.contestId ?? '',
    modeId: strings.modeId ?? '',
    difficultyId: strings.difficultyId ?? '',
    durationSeconds: ints.durationSeconds ?? 0,
    rulesetVersion: ints.rulesetVersion ?? 0,
    contentVersion: strings.contentVersion ?? '',
    generatorVersion: ints.generatorVersion ?? 0,
    seedPoolVersion: ints.seedPoolVersion ?? 0,
    stationContinent: stationContinentValue,
    variantNonce,
    packLength,
    maxScore: ints.maxScore ?? 0,
    items,
  };
  const expectedMaxScore = computeMaxScore(pack);
  if (pack.maxScore !== expectedMaxScore) {
    return { ok: false, reason: 'maxScore formula mismatch' };
  }
  return { ok: true, pack };
}

export function decodePackBytes(bytes: Uint8Array): PackDecodeResult {
  const magic = asciiBytes(LBP1_MAGIC);
  if (bytes.length < magic.length) return { ok: false, reason: 'short pack' };
  for (let i = 0; i < magic.length; i += 1) {
    if (bytes[i] !== magic[i]) return { ok: false, reason: 'bad magic' };
  }
  let value: LbcValue;
  try {
    value = lbc1Decode(bytes.subarray(magic.length));
  } catch (err) {
    return {
      ok: false,
      reason: err instanceof LbcError ? err.message : 'lbc1 decode error',
    };
  }
  return packFromValue(value);
}

/** Validates pack fields match expected ticket/manifest metadata. */
export function validatePackMetadata(
  pack: Pack,
  expected: {
    packFormat?: string;
    contestId?: string;
    modeId?: string;
    difficultyId?: string;
    durationSeconds?: number;
    rulesetVersion?: number;
    contentVersion?: string;
    generatorVersion?: number;
    seedPoolVersion?: number;
    stationContinent?: string;
    variantNonce?: string;
    packLength?: number;
    maxScore?: number;
  },
): string | null {
  if (
    expected.packFormat !== undefined &&
    pack.packFormat !== expected.packFormat
  )
    return 'packFormat';
  if (expected.contestId !== undefined && pack.contestId !== expected.contestId)
    return 'contestId';
  if (expected.modeId !== undefined && pack.modeId !== expected.modeId)
    return 'modeId';
  if (
    expected.difficultyId !== undefined &&
    pack.difficultyId !== expected.difficultyId
  )
    return 'difficultyId';
  if (
    expected.durationSeconds !== undefined &&
    pack.durationSeconds !== expected.durationSeconds
  )
    return 'durationSeconds';
  if (
    expected.rulesetVersion !== undefined &&
    pack.rulesetVersion !== expected.rulesetVersion
  )
    return 'rulesetVersion';
  if (
    expected.contentVersion !== undefined &&
    pack.contentVersion !== expected.contentVersion
  )
    return 'contentVersion';
  if (
    expected.generatorVersion !== undefined &&
    pack.generatorVersion !== expected.generatorVersion
  )
    return 'generatorVersion';
  if (
    expected.seedPoolVersion !== undefined &&
    pack.seedPoolVersion !== expected.seedPoolVersion
  )
    return 'seedPoolVersion';
  if (
    expected.stationContinent !== undefined &&
    pack.stationContinent !== expected.stationContinent
  )
    return 'stationContinent';
  if (
    expected.variantNonce !== undefined &&
    pack.variantNonce !== expected.variantNonce
  )
    return 'variantNonce';
  if (
    expected.packLength !== undefined &&
    pack.packLength !== expected.packLength
  )
    return 'packLength';
  if (expected.maxScore !== undefined && pack.maxScore !== expected.maxScore)
    return 'maxScore';
  return null;
}
