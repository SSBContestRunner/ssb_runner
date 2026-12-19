// Signed manifest loading, signature verification and per-request policy evaluation.
// Only signature results are cached; policy (version set, min version, expiry, key
// binding, revocation) is always re-evaluated on every request.

import type { AppConfig } from '../config.ts';
import { issueNewSet } from '../config.ts';
import type { Continent } from '../protocol/constants.ts';
import {
  CONTINENTS,
  DOMAIN_MANIFEST,
  HEX32_RE,
  HEX64_RE,
  MANIFEST_OBJECT_PREFIX,
  PACK_OBJECT_PREFIX,
} from '../protocol/constants.ts';
import {
  base64UrlDecode,
  sha256Hex,
  utf8Decode,
  utf8Encode,
} from '../protocol/crypto.ts';
import type { LbcMap, LbcValue } from '../protocol/lbc1.ts';
import { domainBytes, isLbcMap } from '../protocol/lbc1.ts';
import type { R2Bucket } from '../types.ts';
import { parseStrictJson, StrictJsonError } from '../util/strictJson.ts';
import {
  evaluateManifestPolicy,
  type PolicyPurpose,
  type TrustVersionEntry,
} from './trust.ts';

export interface ManifestEntry {
  packHash: string;
  objectKey: string;
  length: number;
  maxScore: number;
  stationContinent: Continent;
  variantNonce: string;
}

export interface VerifiedManifest {
  alg: string;
  manifestVersion: number;
  issuedAt: number;
  expiresAt: number;
  minManifestVersion: number;
  entries: ManifestEntry[];
  signature: string;
}

export interface TrustRuntime {
  packs: R2Bucket;
  verifyCache: Map<string, boolean>;
  packCache: Map<string, { pack: unknown }>;
}

export const MAX_PACK_CACHE_ENTRIES = 16;

const UNSIGNED_KEYS = new Set([
  'alg',
  'manifestVersion',
  'issuedAt',
  'expiresAt',
  'minManifestVersion',
  'entries',
]);
const ENTRY_KEYS = new Set([
  'packHash',
  'objectKey',
  'length',
  'maxScore',
  'stationContinent',
  'variantNonce',
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function parseManifestJson(text: string): VerifiedManifest | string {
  let parsed: unknown;
  try {
    parsed = parseStrictJson(text);
  } catch (err) {
    return err instanceof StrictJsonError ? `json_${err.code}` : 'json_syntax';
  }
  if (!isRecord(parsed)) return 'not_object';
  for (const key of Object.keys(parsed)) {
    if (key !== 'signature' && !UNSIGNED_KEYS.has(key)) {
      return 'unknown_field';
    }
  }
  for (const key of UNSIGNED_KEYS) {
    if (!(key in parsed)) return 'missing_field';
  }
  if (typeof parsed.alg !== 'string' || parsed.alg.length === 0) return 'alg';
  const ints = [
    'manifestVersion',
    'issuedAt',
    'expiresAt',
    'minManifestVersion',
  ];
  for (const key of ints) {
    const v = parsed[key];
    if (typeof v !== 'number' || !Number.isSafeInteger(v)) return key;
  }
  const manifestVersion = parsed.manifestVersion as number;
  const issuedAt = parsed.issuedAt as number;
  const expiresAt = parsed.expiresAt as number;
  const minManifestVersion = parsed.minManifestVersion as number;
  if (manifestVersion < 1 || minManifestVersion < 1) return 'version_range';
  if (expiresAt <= issuedAt) return 'expiry_range';
  if (!Array.isArray(parsed.entries)) return 'entries';
  const entries: ManifestEntry[] = [];
  let prevHash = '';
  const seen = new Set<string>();
  for (const rawEntry of parsed.entries) {
    if (!isRecord(rawEntry)) return 'entry_object';
    for (const key of Object.keys(rawEntry)) {
      if (!ENTRY_KEYS.has(key)) return 'entry_unknown_field';
    }
    for (const key of ENTRY_KEYS) {
      if (!(key in rawEntry)) return 'entry_missing_field';
    }
    const packHash = rawEntry.packHash as string;
    const objectKey = rawEntry.objectKey as string;
    const length = rawEntry.length as number;
    const maxScore = rawEntry.maxScore as number;
    const stationContinent = rawEntry.stationContinent as string;
    const variantNonce = rawEntry.variantNonce as string;
    if (typeof packHash !== 'string' || !HEX64_RE.test(packHash)) {
      return 'entry_pack_hash';
    }
    if (prevHash !== '' && packHash <= prevHash) {
      return 'entry_order';
    }
    if (seen.has(packHash)) return 'entry_duplicate';
    seen.add(packHash);
    prevHash = packHash;
    if (
      typeof objectKey !== 'string' ||
      !objectKey.startsWith(PACK_OBJECT_PREFIX) ||
      !HEX64_RE.test(objectKey.slice(PACK_OBJECT_PREFIX.length))
    ) {
      return 'entry_object_key';
    }
    if (
      typeof length !== 'number' ||
      !Number.isSafeInteger(length) ||
      length < 1
    ) {
      return 'entry_length';
    }
    if (
      typeof maxScore !== 'number' ||
      !Number.isSafeInteger(maxScore) ||
      maxScore < 1
    ) {
      return 'entry_max_score';
    }
    if (
      typeof stationContinent !== 'string' ||
      !(CONTINENTS as readonly string[]).includes(stationContinent)
    ) {
      return 'entry_continent';
    }
    if (typeof variantNonce !== 'string' || !HEX32_RE.test(variantNonce)) {
      return 'entry_nonce';
    }
    entries.push({
      packHash,
      objectKey,
      length,
      maxScore,
      stationContinent: stationContinent as Continent,
      variantNonce,
    });
  }
  if (typeof parsed.signature !== 'string' || parsed.signature.length === 0) {
    return 'signature';
  }
  return {
    alg: parsed.alg,
    manifestVersion,
    issuedAt,
    expiresAt,
    minManifestVersion,
    entries,
    signature: parsed.signature,
  };
}

function manifestMap(manifest: VerifiedManifest): LbcMap {
  return {
    alg: manifest.alg,
    manifestVersion: manifest.manifestVersion,
    issuedAt: manifest.issuedAt,
    expiresAt: manifest.expiresAt,
    minManifestVersion: manifest.minManifestVersion,
    entries: manifest.entries.map((entry) => ({
      packHash: entry.packHash,
      objectKey: entry.objectKey,
      length: entry.length,
      maxScore: entry.maxScore,
      stationContinent: entry.stationContinent,
      variantNonce: entry.variantNonce,
    })),
  };
}

export async function manifestCanonicalDigest(
  manifest: VerifiedManifest,
): Promise<string> {
  return sha256Hex(domainBytes(DOMAIN_MANIFEST, manifestMap(manifest)));
}

export async function verifyManifestSignature(
  manifest: VerifiedManifest,
  entry: TrustVersionEntry,
  runtime: TrustRuntime,
  cacheKeySuffix: string,
): Promise<{ ok: boolean; digest: string; reason?: string }> {
  const map = manifestMap(manifest);
  const bytes = domainBytes(DOMAIN_MANIFEST, map);
  const digest = await sha256Hex(bytes);
  // Signature must be part of the cache key: two manifests with identical unsigned
  // bytes but different signatures must not share a cached verification result.
  const cacheKey = `${manifest.manifestVersion}|${digest}|${entry.keyId}|${manifest.signature}|${cacheKeySuffix}`;
  const cached = runtime.verifyCache.get(cacheKey);
  if (cached !== undefined) {
    return {
      ok: cached,
      digest,
      reason: cached ? undefined : 'cached_invalid',
    };
  }
  if (manifest.alg !== entry.alg) {
    runtime.verifyCache.set(cacheKey, false);
    return { ok: false, digest, reason: 'alg_mismatch' };
  }
  let signatureBytes: Uint8Array;
  try {
    signatureBytes = base64UrlDecode(manifest.signature);
  } catch {
    runtime.verifyCache.set(cacheKey, false);
    return { ok: false, digest, reason: 'signature_decode' };
  }
  if (signatureBytes.length !== 64) {
    runtime.verifyCache.set(cacheKey, false);
    return { ok: false, digest, reason: 'signature_length' };
  }
  let ok = false;
  try {
    const keyBytes = new Uint8Array(entry.publicKeyBytes.length);
    keyBytes.set(entry.publicKeyBytes);
    const key = await crypto.subtle.importKey(
      'raw',
      keyBytes as unknown as BufferSource,
      { name: 'Ed25519' },
      false,
      ['verify'],
    );
    const dataCopy = new Uint8Array(bytes.length);
    dataCopy.set(bytes);
    ok = await crypto.subtle.verify(
      { name: 'Ed25519' },
      key,
      signatureBytes as unknown as BufferSource,
      dataCopy as unknown as BufferSource,
    );
  } catch {
    ok = false;
  }
  runtime.verifyCache.set(cacheKey, ok);
  if (runtime.verifyCache.size > 256) {
    const firstKey = runtime.verifyCache.keys().next().value;
    if (firstKey !== undefined) runtime.verifyCache.delete(firstKey);
  }
  return { ok, digest, reason: ok ? undefined : 'signature_invalid' };
}

export type ManifestLoadResult =
  | {
      ok: true;
      manifest: VerifiedManifest;
      entry: ManifestEntry;
      digest: string;
      keyId: string;
    }
  | {
      ok: false;
      code: 'manifest_untrusted' | 'pack_integrity_failed' | 'not_committed';
      reason: string;
    };

export async function loadTrustedManifest(
  runtime: TrustRuntime,
  config: AppConfig,
  options: {
    manifestVersion: number;
    purpose: PolicyPurpose;
    packHash: string;
    now: number;
    ticketExpiresAt?: number;
    requireFreshForNew?: number;
  },
): Promise<ManifestLoadResult> {
  const policy = evaluateManifestPolicy(
    config.trust,
    options.manifestVersion,
    options.purpose,
    issueNewSet(config),
  );
  if (!policy.ok) {
    return { ok: false, code: 'manifest_untrusted', reason: policy.reason };
  }
  const trustEntry = policy.entry;
  const key = `${MANIFEST_OBJECT_PREFIX}${options.manifestVersion}.json`;
  let object: Awaited<ReturnType<R2Bucket['get']>>;
  try {
    object = await runtime.packs.get(key);
  } catch {
    return { ok: false, code: 'not_committed', reason: 'manifest_read_error' };
  }
  if (!object) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_missing',
    };
  }
  let text: string;
  try {
    text = utf8Decode(new Uint8Array(await object.arrayBuffer()));
  } catch {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_encoding',
    };
  }
  const parsed = parseManifestJson(text);
  if (typeof parsed === 'string') {
    return { ok: false, code: 'manifest_untrusted', reason: parsed };
  }
  const manifest = parsed;
  if (manifest.manifestVersion !== options.manifestVersion) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'version_mismatch',
    };
  }
  const auditWindowMs = config.auditWindowDays * 86_400_000;
  if (options.now > manifest.expiresAt) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_expired',
    };
  }
  if (options.ticketExpiresAt !== undefined) {
    if (manifest.expiresAt < options.ticketExpiresAt + auditWindowMs) {
      return {
        ok: false,
        code: 'manifest_untrusted',
        reason: 'expiry_coverage',
      };
    }
  } else if (options.requireFreshForNew !== undefined) {
    if (manifest.expiresAt < options.requireFreshForNew + auditWindowMs) {
      return {
        ok: false,
        code: 'manifest_untrusted',
        reason: 'expiry_coverage',
      };
    }
  }
  if (manifest.minManifestVersion > config.minManifestVersion) {
    // Manifest claims a higher floor than the deployed floor; still accept only if
    // the manifest version itself satisfies deployed policy, but treat malformed
    // self-claims as untrusted.
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_floor_conflict',
    };
  }
  const verified = await verifyManifestSignature(
    manifest,
    trustEntry,
    runtime,
    options.packHash,
  );
  if (!verified.ok) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: verified.reason ?? 'signature_invalid',
    };
  }
  const entry = manifest.entries.find((e) => e.packHash === options.packHash);
  if (!entry) {
    return {
      ok: false,
      code: 'pack_integrity_failed',
      reason: 'entry_missing',
    };
  }
  return {
    ok: true,
    manifest,
    entry,
    digest: verified.digest,
    keyId: trustEntry.keyId,
  };
}

export type IssueManifestResult =
  | { ok: true; digest: string; entryCount: number }
  | {
      ok: false;
      code: 'manifest_untrusted' | 'not_committed';
      reason: string;
    };

/** Verifies that a manifest version is trusted and signed for new issuance. */
export async function verifyManifestForIssue(
  runtime: TrustRuntime,
  config: AppConfig,
  manifestVersion: number,
  now: number,
): Promise<IssueManifestResult> {
  const policy = evaluateManifestPolicy(
    config.trust,
    manifestVersion,
    'new',
    issueNewSet(config),
  );
  if (!policy.ok) {
    return { ok: false, code: 'manifest_untrusted', reason: policy.reason };
  }
  const key = `${MANIFEST_OBJECT_PREFIX}${manifestVersion}.json`;
  let object: Awaited<ReturnType<R2Bucket['get']>>;
  try {
    object = await runtime.packs.get(key);
  } catch {
    return { ok: false, code: 'not_committed', reason: 'manifest_read_error' };
  }
  if (!object) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_missing',
    };
  }
  let text: string;
  try {
    text = utf8Decode(new Uint8Array(await object.arrayBuffer()));
  } catch {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_encoding',
    };
  }
  const parsed = parseManifestJson(text);
  if (typeof parsed === 'string') {
    return { ok: false, code: 'manifest_untrusted', reason: parsed };
  }
  const manifest = parsed;
  if (manifest.manifestVersion !== manifestVersion) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'version_mismatch',
    };
  }
  if (now > manifest.expiresAt) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_expired',
    };
  }
  const freshUntil =
    now +
    config.startGraceMs +
    config.versions.durationSeconds * 1000 +
    config.submitGraceMs +
    config.auditWindowDays * 86_400_000;
  if (manifest.expiresAt < freshUntil) {
    return { ok: false, code: 'manifest_untrusted', reason: 'expiry_coverage' };
  }
  if (manifest.minManifestVersion > config.minManifestVersion) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_floor_conflict',
    };
  }
  const verified = await verifyManifestSignature(
    manifest,
    policy.entry,
    runtime,
    '',
  );
  if (!verified.ok) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: verified.reason ?? 'signature_invalid',
    };
  }
  return {
    ok: true,
    digest: verified.digest,
    entryCount: manifest.entries.length,
  };
}

export type ManifestDocumentResult =
  | { ok: true; manifest: VerifiedManifest; digest: string; keyId: string }
  | {
      ok: false;
      code: 'manifest_untrusted' | 'not_committed';
      reason: string;
    };

/**
 * Loads and verifies a full manifest document (all entries) for a version under the
 * given purpose. Used by admin rebind/reconcile checks; policy is evaluated per call.
 */
export async function loadManifestDocument(
  runtime: TrustRuntime,
  config: AppConfig,
  manifestVersion: number,
  purpose: PolicyPurpose,
  now: number,
): Promise<ManifestDocumentResult> {
  const policy = evaluateManifestPolicy(
    config.trust,
    manifestVersion,
    purpose,
    issueNewSet(config),
  );
  if (!policy.ok) {
    return { ok: false, code: 'manifest_untrusted', reason: policy.reason };
  }
  const key = `${MANIFEST_OBJECT_PREFIX}${manifestVersion}.json`;
  let object: Awaited<ReturnType<R2Bucket['get']>>;
  try {
    object = await runtime.packs.get(key);
  } catch {
    return { ok: false, code: 'not_committed', reason: 'manifest_read_error' };
  }
  if (!object) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_missing',
    };
  }
  let text: string;
  try {
    text = utf8Decode(new Uint8Array(await object.arrayBuffer()));
  } catch {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_encoding',
    };
  }
  const parsed = parseManifestJson(text);
  if (typeof parsed === 'string') {
    return { ok: false, code: 'manifest_untrusted', reason: parsed };
  }
  const manifest = parsed;
  if (manifest.manifestVersion !== manifestVersion) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'version_mismatch',
    };
  }
  if (now > manifest.expiresAt) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_expired',
    };
  }
  if (manifest.minManifestVersion > config.minManifestVersion) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: 'manifest_floor_conflict',
    };
  }
  const verified = await verifyManifestSignature(
    manifest,
    policy.entry,
    runtime,
    '',
  );
  if (!verified.ok) {
    return {
      ok: false,
      code: 'manifest_untrusted',
      reason: verified.reason ?? 'signature_invalid',
    };
  }
  return {
    ok: true,
    manifest,
    digest: verified.digest,
    keyId: policy.entry.keyId,
  };
}

export type { LbcValue };
