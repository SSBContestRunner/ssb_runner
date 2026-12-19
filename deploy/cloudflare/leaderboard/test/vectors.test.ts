import assert from 'node:assert/strict';
import test from 'node:test';
import { parseConfig } from '../src/config.ts';
import {
  computeBoardKey,
  windowKeysForEndedAt,
} from '../src/protocol/board.ts';
import {
  normalizeCallsign,
  normalizeExchange,
} from '../src/protocol/callsign.ts';
import { base64UrlDecode, sha256Hex } from '../src/protocol/crypto.ts';
import { domainBytes } from '../src/protocol/lbc1.ts';
import {
  computeMaxScore,
  decodePackBytes,
  encodePack,
  type Pack,
  packHashOf,
  packToMap,
} from '../src/protocol/pack.ts';
import { checkScoreBounds, scoreSubmission } from '../src/protocol/scoring.ts';
import { validateTimeline } from '../src/protocol/timeline.ts';
import {
  loadTrustedManifest,
  type TrustRuntime,
} from '../src/trust/manifest.ts';
import {
  evaluateManifestPolicy,
  parseTrustConfig,
} from '../src/trust/trust.ts';
import {
  DOMAIN_MANIFEST,
  DOMAIN_PAYLOAD_TEST_ONLY_NONE,
} from './fixturesConstants.ts';
import { loadFixtures } from './harness/fixtures.ts';
import { MemoryR2 } from './harness/memory-r2.ts';

const fixtures = loadFixtures();
const vectors = fixtures.vectors;

test('normalization vectors match shared fixture', () => {
  for (const item of vectors.normalization) {
    if (item.kind === 'callsign') {
      const result = normalizeCallsign(item.input);
      assert.equal(
        result.ok,
        item.ok,
        `callsign ${JSON.stringify(item.input)}`,
      );
      if (result.ok && item.ok) {
        assert.equal(result.normalized, item.normalized);
      }
    } else {
      const result = normalizeExchange(item.input, item.contestId);
      assert.equal(
        result.ok,
        item.ok,
        `exchange ${JSON.stringify(item.input)}`,
      );
      if (result.ok && item.ok) {
        assert.equal(result.normalized, item.normalized);
      }
    }
  }
});

test('pack binary decode, encode, hashes and maxScore match fixture', async () => {
  for (const name of ['small', 'legacy'] as const) {
    const bytes =
      name === 'small' ? fixtures.packSmallBytes : fixtures.packLegacyBytes;
    const decoded = decodePackBytes(bytes);
    assert.equal(decoded.ok, true, `decode ${name}`);
    if (!decoded.ok) continue;
    const pack = decoded.pack;
    assert.deepEqual(pack, vectors.packs[name]);
    assert.equal(await packHashOf(pack), vectors.packs.hashes[name].packHash);
    assert.equal(
      await sha256Hex(bytes),
      vectors.packs.hashes[name].objectSha256,
    );
    assert.equal(bytes.length, vectors.packs.hashes[name].bytesLength);
    assert.deepEqual(encodePack(pack), bytes);
    assert.equal(computeMaxScore(pack), pack.maxScore);
  }
});

test('pack hash sensitivity vectors', async () => {
  const small = vectors.packs.small as Pack;
  const baseHash = await packHashOf(small);
  for (const entry of vectors.packs.hashSensitivity) {
    const clone = {
      ...small,
      items: small.items.map((i) => ({ ...i })),
    } as Pack & {
      poolEpoch?: number;
    };
    if (entry.field === 'poolEpoch') {
      // poolEpoch is not part of packMap/packHash.
      (clone as unknown as Record<string, unknown>).poolEpoch = entry.value;
      assert.equal(await packHashOf(clone), baseHash);
      continue;
    }
    (clone as unknown as Record<string, unknown>)[entry.field] = entry.value;
    if (entry.field === 'maxScore') {
      // maxScore is hashed even when it no longer matches the formula.
      const hash = await packHashOf(clone);
      assert.notEqual(hash, baseHash);
    } else {
      const hash = await packHashOf(clone);
      assert.notEqual(hash, baseHash);
    }
  }
});

test('strict pack decoder rejects malformed binaries', () => {
  const bytes = fixtures.packSmallBytes;
  // trailing byte
  const trailing = new Uint8Array(bytes.length + 1);
  trailing.set(bytes);
  assert.equal(decodePackBytes(trailing).ok, false);
  // bad magic
  const badMagic = new Uint8Array(bytes);
  badMagic[0] = 0x58;
  assert.equal(decodePackBytes(badMagic).ok, false);
  // truncated
  assert.equal(decodePackBytes(bytes.slice(0, bytes.length - 3)).ok, false);
});

test('canonical payload hash vectors', async () => {
  for (const entry of vectors.payloads) {
    const p = entry.payload;
    const map = {
      schemaVersion: p.schemaVersion,
      ticketId: p.ticketId,
      runId: p.runId,
      packHash: p.packHash,
      finishedAtMs: p.finishedAtMs,
      served: p.served.map((s: any) => ({ ordinal: s.ordinal, atMs: s.atMs })),
      answers: p.answers.map((a: any) => ({
        ordinal: a.ordinal,
        atMs: a.atMs,
        callsign: a.callsign,
        exchange: a.exchange,
      })),
    };
    const hash = await sha256Hex(domainBytes('lb:v1:submit\n', map));
    assert.equal(hash, entry.sha256, entry.name);
  }
});

test('scoring vectors match shared fixture and upper bounds hold for legal packs', () => {
  const packs: Record<string, Pack> = {
    small: vectors.packs.small,
    legacy: vectors.packs.legacy,
  };
  for (const entry of vectors.scoring) {
    const pack = packs[entry.pack];
    assert.ok(pack);
    const result = scoreSubmission(
      pack,
      entry.stationContinent,
      entry.served,
      entry.answers,
    );
    for (const [key, expected] of Object.entries(entry.expected)) {
      const actual = (result as unknown as Record<string, unknown>)[key];
      if (Array.isArray(expected)) {
        assert.deepEqual(actual, expected, `${entry.name}.${key}`);
      } else if (typeof expected === 'number' && !Number.isInteger(expected)) {
        assert.ok(
          Math.abs((actual as number) - expected) < 1e-12,
          `${entry.name}.${key}`,
        );
      } else {
        assert.equal(actual, expected, `${entry.name}.${key}`);
      }
    }
    if (entry.stationContinent === pack.stationContinent) {
      const bounds = checkScoreBounds(pack, entry.stationContinent, result);
      assert.equal(bounds.ok, true, `${entry.name} bounds`);
    }
  }
});

test('timeline vectors match shared fixture', () => {
  for (const entry of vectors.timeline) {
    const result = validateTimeline(entry.input);
    assert.equal(result.ok, entry.expected.ok, entry.name);
    if (!result.ok && entry.expected.ok === false) {
      assert.equal(result.code, entry.expected.code, entry.name);
    }
  }
});

test('boardKey and window keys match shared fixture', async () => {
  const key = await computeBoardKey(vectors.board.inputs);
  assert.equal(key, vectors.board.boardKey);
  // Any dimension change alters the key.
  const changed = await computeBoardKey({
    ...vectors.board.inputs,
    generatorVersion: 2,
  });
  assert.notEqual(changed, key);
  for (const windowCase of vectors.board.windowCases) {
    const keys = windowKeysForEndedAt(windowCase.endedAtMs);
    assert.equal(keys.week, windowCase.week);
    assert.equal(keys.month, windowCase.month);
    assert.equal(keys.all, windowCase.all);
  }
});

test('manifest signature verifies under trust.test.json policy', async () => {
  const trustResult = parseTrustConfig(fixtures.trustText);
  assert.equal(trustResult.ok, true);
  if (!trustResult.ok) return;
  const policy = evaluateManifestPolicy(
    trustResult.config,
    1,
    'existing',
    new Set([1]),
  );
  assert.equal(policy.ok, true);
  if (!policy.ok) return;
  const manifest = fixtures.manifest;
  const { signature, ...unsigned } = manifest;
  const bytes = domainBytes(DOMAIN_MANIFEST, unsigned);
  assert.equal(await sha256Hex(bytes), vectors.manifest.canonicalBytesSha256);
  const key = await crypto.subtle.importKey(
    'raw',
    base64UrlDecode(
      vectors.manifest.publicKeyBase64Url,
    ) as unknown as BufferSource,
    { name: 'Ed25519' },
    false,
    ['verify'],
  );
  const ok = await crypto.subtle.verify(
    { name: 'Ed25519' },
    key,
    base64UrlDecode(signature) as unknown as BufferSource,
    bytes as unknown as BufferSource,
  );
  assert.equal(ok, true);

  // End-to-end trust module load from R2.
  const r2 = new MemoryR2();
  await r2.put('manifests/v1.json', fixtures.manifestText);
  const runtime: TrustRuntime = {
    packs: r2,
    verifyCache: new Map(),
    packCache: new Map(),
  };
  const configResult = parseConfig({
    HOST_MODE: 'web',
    ALLOWED_ORIGINS: 'https://app.ssbrunner.com',
    MANIFEST_TRUST: JSON.stringify({
      minManifestVersion: 1,
      versions: fixtures.trust.versions,
    }),
    ISSUE_NEW_MANIFEST_VERSIONS: '[1]',
    MIN_MANIFEST_VERSION: '1',
    LB_SERVER_SECRET: 'test-server-secret-0123456789abcdef',
    VERSIONS: undefined,
  });
  assert.equal(configResult.ok, true);
  if (!configResult.ok) return;
  const loaded = await loadTrustedManifest(runtime, configResult.config, {
    manifestVersion: 1,
    purpose: 'existing',
    packHash: vectors.packs.hashes.small.packHash,
    now: fixtures.manifest.issuedAt,
    ticketExpiresAt: fixtures.manifest.issuedAt + 1_890_000,
  });
  assert.equal(loaded.ok, true);
  if (loaded.ok) {
    assert.equal(loaded.entry.length, 6);
    assert.equal(loaded.entry.maxScore, 84);
  }
});

test('error matrix fixture contains every protocol v1 case', () => {
  const cases = new Map<string, any>(
    vectors.errors.map((entry: any) => [entry.case, entry]),
  );
  const expected: Array<[string, number, string]> = [
    ['unauthorized', 401, 'unauthorized'],
    ['not-owned', 404, 'not_found'],
    ['malformed-first', 400, 'malformed_payload'],
    ['malformed-second', 400, 'malformed_payload'],
    ['malformed-third', 422, 'malformed_attempts_exceeded'],
    ['too-large', 413, 'payload_too_large'],
    ['payload-conflict', 409, 'run_payload_conflict'],
    ['abandoned', 409, 'abandoned'],
    ['expired', 410, 'ticket_expired'],
    ['voided', 410, 'ticket_voided'],
    ['semantic-reject', 422, 'semantic_rejection'],
    ['manifest-untrusted', 503, 'manifest_untrusted'],
    ['pack-integrity-failed', 503, 'pack_integrity_failed'],
    ['not-committed', 503, 'not_committed'],
    ['outcome-unknown', 503, 'outcome_unknown'],
    ['pending', 202, 'pending'],
  ];
  for (const [name, status, code] of expected) {
    const entry = cases.get(name);
    assert.ok(entry, `missing case ${name}`);
    assert.equal(entry.status, status, `${name}.status`);
    assert.equal(entry.code, code, `${name}.code`);
  }
  assert.equal(cases.get('malformed-third').rejectionRow, true);
  assert.equal(cases.get('malformed-third').runWritten, false);
  assert.equal(cases.get('semantic-reject').runWritten, true);
  assert.equal(cases.get('too-large').bodyRead, false);
  assert.equal(cases.get('unauthorized').bodyRead, false);
  assert.equal(cases.get('not-owned').bodyRead, false);
  assert.equal(vectors.constants.payloadMaxBytes, 262_144);
  assert.equal(vectors.constants.malformedAttemptLimit, 3);
  assert.equal(vectors.constants.consentVersion, '2026-12-15');
});

// keep unused import lint quiet without changing exports
void DOMAIN_PAYLOAD_TEST_ONLY_NONE;
void packToMap;
