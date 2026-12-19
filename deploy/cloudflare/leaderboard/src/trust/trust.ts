// Read-only manifest trust configuration parsing and validation.
// Each manifestVersion maps to exactly one { keyId, alg, publicKey } binding.

import { base64UrlDecode } from '../protocol/crypto.ts';
import { parseStrictJson, StrictJsonError } from '../util/strictJson.ts';

export interface TrustVersionEntry {
  manifestVersion: number;
  keyId: string;
  alg: string;
  publicKey: string;
  publicKeyBytes: Uint8Array;
  acceptExisting: boolean;
  issueNew: boolean;
  revoked: boolean;
}

export interface TrustConfig {
  minManifestVersion: number;
  versions: Map<number, TrustVersionEntry>;
}

export type TrustParseResult =
  | { ok: true; config: TrustConfig }
  | { ok: false; error: string };

const ALG_WHITELIST = new Set(['Ed25519']);
const ENTRY_KEYS = new Set([
  'keyId',
  'alg',
  'publicKey',
  'acceptExisting',
  'issueNew',
  'revoked',
]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return (
    value !== null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.getPrototypeOf(value) === Object.prototype
  );
}

/**
 * Parses MANIFEST_TRUST JSON. Accepts either the fixture shape
 * `{ minManifestVersion, versions: { "1": { keyId, alg, publicKey, acceptExisting, issueNew } } }`
 * or a bare `{ "1": { ... } }` version map with `minManifestVersion` supplied separately.
 */
export function parseTrustConfig(
  raw: string,
  minManifestVersionOverride?: number,
): TrustParseResult {
  if (typeof raw !== 'string' || raw.trim().length === 0) {
    return { ok: false, error: 'manifest trust missing' };
  }
  let parsed: unknown;
  try {
    parsed = parseStrictJson(raw);
  } catch (err) {
    return {
      ok: false,
      error: `manifest trust invalid JSON: ${
        err instanceof StrictJsonError ? err.code : 'syntax'
      }`,
    };
  }
  if (!isPlainObject(parsed)) {
    return { ok: false, error: 'manifest trust must be an object' };
  }
  let versionsRaw: unknown;
  let minVersion: number | undefined = minManifestVersionOverride;
  if ('versions' in parsed) {
    for (const key of Object.keys(parsed)) {
      if (key !== 'versions' && key !== 'minManifestVersion') {
        return { ok: false, error: `manifest trust unknown field ${key}` };
      }
    }
    versionsRaw = parsed.versions;
    const topMin = parsed.minManifestVersion;
    if (topMin !== undefined) {
      if (
        typeof topMin !== 'number' ||
        !Number.isSafeInteger(topMin) ||
        topMin < 1
      ) {
        return {
          ok: false,
          error: 'manifest trust minManifestVersion invalid',
        };
      }
      if (minManifestVersionOverride !== undefined && minVersion !== topMin) {
        return {
          ok: false,
          error: 'manifest trust minManifestVersion mismatch with env',
        };
      }
      minVersion = topMin;
    }
  } else {
    versionsRaw = parsed;
  }
  if (!isPlainObject(versionsRaw)) {
    return { ok: false, error: 'manifest trust versions must be an object' };
  }
  if (minVersion === undefined) {
    return { ok: false, error: 'manifest trust minManifestVersion missing' };
  }
  if (!Number.isSafeInteger(minVersion) || minVersion < 1) {
    return { ok: false, error: 'manifest trust minManifestVersion invalid' };
  }
  const versions = new Map<number, TrustVersionEntry>();
  const seenKeyIds = new Set<string>();
  for (const [versionKey, rawEntry] of Object.entries(versionsRaw)) {
    if (!/^[1-9][0-9]*$/.test(versionKey)) {
      return { ok: false, error: 'manifest trust version key invalid' };
    }
    const manifestVersion = Number(versionKey);
    if (!Number.isSafeInteger(manifestVersion)) {
      return { ok: false, error: 'manifest trust version out of range' };
    }
    if (!isPlainObject(rawEntry)) {
      return { ok: false, error: 'manifest trust entry must be an object' };
    }
    for (const key of Object.keys(rawEntry)) {
      if (!ENTRY_KEYS.has(key)) {
        return {
          ok: false,
          error: `manifest trust entry unknown field ${key}`,
        };
      }
    }
    const keyId = rawEntry.keyId;
    const alg = rawEntry.alg;
    const publicKey = rawEntry.publicKey;
    if (typeof keyId !== 'string' || keyId.length === 0 || keyId.length > 128) {
      return { ok: false, error: 'manifest trust keyId invalid' };
    }
    if (typeof alg !== 'string' || !ALG_WHITELIST.has(alg)) {
      return { ok: false, error: 'manifest trust alg not whitelisted' };
    }
    if (typeof publicKey !== 'string' || publicKey.length === 0) {
      return { ok: false, error: 'manifest trust publicKey missing' };
    }
    let publicKeyBytes: Uint8Array;
    try {
      publicKeyBytes = base64UrlDecode(publicKey);
    } catch {
      return { ok: false, error: 'manifest trust publicKey invalid base64url' };
    }
    if (publicKeyBytes.length !== 32) {
      return { ok: false, error: 'manifest trust publicKey length invalid' };
    }
    const acceptExisting = rawEntry.acceptExisting ?? true;
    const issueNew = rawEntry.issueNew ?? false;
    const revoked = rawEntry.revoked ?? false;
    if (typeof acceptExisting !== 'boolean') {
      return { ok: false, error: 'manifest trust acceptExisting invalid' };
    }
    if (typeof issueNew !== 'boolean') {
      return { ok: false, error: 'manifest trust issueNew invalid' };
    }
    if (typeof revoked !== 'boolean') {
      return { ok: false, error: 'manifest trust revoked invalid' };
    }
    if (seenKeyIds.has(keyId)) {
      return {
        ok: false,
        error: 'manifest trust keyId reused across versions',
      };
    }
    seenKeyIds.add(keyId);
    if (versions.has(manifestVersion)) {
      return { ok: false, error: 'manifest trust duplicate version' };
    }
    versions.set(manifestVersion, {
      manifestVersion,
      keyId,
      alg,
      publicKey,
      publicKeyBytes,
      acceptExisting,
      issueNew,
      revoked,
    });
  }
  if (versions.size === 0) {
    return { ok: false, error: 'manifest trust has no versions' };
  }
  for (const entry of versions.values()) {
    if (entry.manifestVersion < minVersion && entry.acceptExisting) {
      return {
        ok: false,
        error: 'manifest trust acceptExisting version below minimum',
      };
    }
  }
  return {
    ok: true,
    config: { minManifestVersion: minVersion, versions },
  };
}

export function issueNewVersions(trust: TrustConfig): number[] {
  const out: number[] = [];
  for (const entry of trust.versions.values()) {
    if (
      entry.issueNew &&
      entry.acceptExisting &&
      !entry.revoked &&
      entry.manifestVersion >= trust.minManifestVersion
    ) {
      out.push(entry.manifestVersion);
    }
  }
  return out.sort((a, b) => a - b);
}

export type PolicyPurpose = 'existing' | 'new';

export type PolicyResult =
  | { ok: true; entry: TrustVersionEntry }
  | { ok: false; reason: string };

/** Evaluates trust policy at request time; never cached. */
export function evaluateManifestPolicy(
  trust: TrustConfig,
  manifestVersion: number,
  purpose: PolicyPurpose,
  issueNewSet: ReadonlySet<number>,
): PolicyResult {
  if (!Number.isSafeInteger(manifestVersion) || manifestVersion < 1) {
    return { ok: false, reason: 'invalid_version' };
  }
  if (manifestVersion < trust.minManifestVersion) {
    return { ok: false, reason: 'below_min_version' };
  }
  const entry = trust.versions.get(manifestVersion);
  if (!entry) return { ok: false, reason: 'version_not_trusted' };
  if (entry.revoked) return { ok: false, reason: 'version_revoked' };
  if (!ALG_WHITELIST.has(entry.alg)) {
    return { ok: false, reason: 'alg_not_allowed' };
  }
  if (purpose === 'existing') {
    if (!entry.acceptExisting)
      return { ok: false, reason: 'not_accept_existing' };
  } else {
    if (!entry.acceptExisting || !issueNewSet.has(manifestVersion)) {
      return { ok: false, reason: 'not_issue_new' };
    }
  }
  return { ok: true, entry };
}
