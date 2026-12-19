// R2 pack fetch, strict decode, content hash verification and small isolate LRU.
// Policy is never cached here: callers must evaluate trust policy per request.

import { HEX64_RE, PACK_OBJECT_PREFIX } from '../protocol/constants.ts';
import { sha256Hex } from '../protocol/crypto.ts';
import {
  decodePackBytes,
  type Pack,
  packHashOf,
  validatePackMetadata,
} from '../protocol/pack.ts';
import type { ManifestEntry, TrustRuntime } from '../trust/manifest.ts';
import { MAX_PACK_CACHE_ENTRIES } from '../trust/manifest.ts';

export interface PackTicketFacts {
  packHash: string;
  packObjectKey: string;
  packLength: number;
  maxScore: number;
  stationContinent: string;
  variantNonce: string;
  contestId: string;
  modeId: string;
  difficultyId: string;
  durationSeconds: number;
  rulesetVersion: number;
  contentVersion: string;
  generatorVersion: number;
  seedPoolVersion: number;
}

export type PackLoadResult =
  | { ok: true; pack: Pack }
  | {
      ok: false;
      code: 'pack_integrity_failed' | 'not_committed';
      reason: string;
    };

function crossCheckEntryAndTicket(
  entry: ManifestEntry,
  ticket: PackTicketFacts,
): string | null {
  if (entry.packHash !== ticket.packHash) return 'entry_pack_hash';
  if (entry.objectKey !== ticket.packObjectKey) return 'entry_object_key';
  if (entry.length !== ticket.packLength) return 'entry_length';
  if (entry.maxScore !== ticket.maxScore) return 'entry_max_score';
  if (entry.stationContinent !== ticket.stationContinent) {
    return 'entry_continent';
  }
  if (entry.variantNonce !== ticket.variantNonce) return 'entry_nonce';
  return null;
}

export function clearPackCache(runtime: TrustRuntime): void {
  runtime.packCache.clear();
}

export async function loadPackForTicket(
  runtime: TrustRuntime,
  entry: ManifestEntry,
  ticket: PackTicketFacts,
): Promise<PackLoadResult> {
  const cross = crossCheckEntryAndTicket(entry, ticket);
  if (cross !== null) {
    return { ok: false, code: 'pack_integrity_failed', reason: cross };
  }
  if (
    !entry.objectKey.startsWith(PACK_OBJECT_PREFIX) ||
    !HEX64_RE.test(entry.objectKey.slice(PACK_OBJECT_PREFIX.length))
  ) {
    return {
      ok: false,
      code: 'pack_integrity_failed',
      reason: 'object_key_format',
    };
  }
  const cacheKey = `${entry.objectKey}|${entry.packHash}|${entry.variantNonce}`;
  const cached = runtime.packCache.get(cacheKey);
  if (cached) {
    const pack = cached.pack as Pack;
    if (pack.packLength !== ticket.packLength) {
      return {
        ok: false,
        code: 'pack_integrity_failed',
        reason: 'cached_metadata_mismatch',
      };
    }
    return { ok: true, pack };
  }
  let object: Awaited<ReturnType<TrustRuntime['packs']['get']>>;
  try {
    object = await runtime.packs.get(entry.objectKey);
  } catch {
    return { ok: false, code: 'not_committed', reason: 'pack_read_error' };
  }
  if (!object) {
    return { ok: false, code: 'pack_integrity_failed', reason: 'pack_missing' };
  }
  let bytes: Uint8Array;
  try {
    bytes = new Uint8Array(await object.arrayBuffer());
  } catch {
    return { ok: false, code: 'not_committed', reason: 'pack_body_error' };
  }
  const objectHash = await sha256Hex(bytes);
  if (entry.objectKey !== `${PACK_OBJECT_PREFIX}${objectHash}`) {
    return { ok: false, code: 'pack_integrity_failed', reason: 'object_hash' };
  }
  if (objectHash !== ticket.packObjectKey.slice(PACK_OBJECT_PREFIX.length)) {
    return {
      ok: false,
      code: 'pack_integrity_failed',
      reason: 'ticket_object_hash',
    };
  }
  const decoded = decodePackBytes(bytes);
  if (!decoded.ok) {
    return {
      ok: false,
      code: 'pack_integrity_failed',
      reason: `decode_${decoded.reason}`,
    };
  }
  const pack = decoded.pack;
  const canonical = await packHashOf(pack);
  if (canonical !== ticket.packHash || canonical !== entry.packHash) {
    return { ok: false, code: 'pack_integrity_failed', reason: 'pack_hash' };
  }
  const metaMismatch = validatePackMetadata(pack, {
    contestId: ticket.contestId,
    modeId: ticket.modeId,
    difficultyId: ticket.difficultyId,
    durationSeconds: ticket.durationSeconds,
    rulesetVersion: ticket.rulesetVersion,
    contentVersion: ticket.contentVersion,
    generatorVersion: ticket.generatorVersion,
    seedPoolVersion: ticket.seedPoolVersion,
    stationContinent: ticket.stationContinent,
    variantNonce: ticket.variantNonce,
    packLength: entry.length,
    maxScore: entry.maxScore,
  });
  if (metaMismatch !== null) {
    return {
      ok: false,
      code: 'pack_integrity_failed',
      reason: `metadata_${metaMismatch}`,
    };
  }
  runtime.packCache.set(cacheKey, { pack });
  if (runtime.packCache.size > MAX_PACK_CACHE_ENTRIES) {
    const first = runtime.packCache.keys().next().value;
    if (first !== undefined) runtime.packCache.delete(first);
  }
  return { ok: true, pack };
}
