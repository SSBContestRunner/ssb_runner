// Narrow seed-pool ingest Worker. Exposes ONLY
// POST /api/lb/ingest/v1/seed-pool/batches with its own shared-secret Bearer
// credential; writes only seed_pool and seed_pool_batches. No arbitrary SQL/tables.

import type { AppConfig } from './config.ts';
import { dbAll, dbBatch, dbFirst, stmt } from './db/client.ts';
import { assertExactKeys, readJsonObject } from './http/body.ts';
import { type Clock, systemClock } from './http/context.ts';
import {
  jsonResponse,
  ProblemError,
  problem,
  problemFromError,
} from './http/problem.ts';
import type { Continent } from './protocol/constants.ts';
import {
  CONTINENTS,
  HEX32_RE,
  HEX64_RE,
  PACK_OBJECT_PREFIX,
} from './protocol/constants.ts';
import {
  sha256Hex,
  timingSafeEqualString,
  utf8Decode,
} from './protocol/crypto.ts';
import {
  decodePackBytes,
  type Pack,
  packHashOf,
  validatePackMetadata,
} from './protocol/pack.ts';
import type { TrustRuntime } from './trust/manifest.ts';
import { loadManifestDocument } from './trust/manifest.ts';
import {
  issueNewVersions,
  parseTrustConfig,
  type TrustConfig,
} from './trust/trust.ts';
import type { D1Database, IngestEnv, R2Bucket } from './types.ts';
import { parseStrictJson } from './util/strictJson.ts';

export interface IngestConfig {
  trust: TrustConfig;
  issueNew: number[];
  minManifestVersion: number;
  auditWindowDays: number;
  versions: {
    contestId: string;
    modeId: string;
    difficultyId: string;
    rulesetVersion: number;
    contentVersion: string;
    generatorVersion: number;
    seedPoolVersion: number;
  };
}

function parseIntEnv(
  env: Record<string, unknown>,
  key: string,
  fallback?: number,
): number | null {
  const raw = env[key];
  if (raw === undefined || raw === null || raw === '') {
    return fallback === undefined ? null : fallback;
  }
  const str = String(raw);
  if (!/^[0-9]+$/.test(str)) return null;
  const value = Number(str);
  return Number.isSafeInteger(value) ? value : null;
}

function parseIngestConfig(
  env: Record<string, unknown>,
): IngestConfig | string {
  const minManifestVersion = parseIntEnv(env, 'MIN_MANIFEST_VERSION');
  if (minManifestVersion === null) return 'MIN_MANIFEST_VERSION invalid';
  const trustRaw = env.MANIFEST_TRUST;
  if (typeof trustRaw !== 'string') return 'MANIFEST_TRUST missing';
  const trustResult = parseTrustConfig(trustRaw, minManifestVersion);
  if (!trustResult.ok) return trustResult.error;
  let issueNew = issueNewVersions(trustResult.config);
  const issueRaw = env.ISSUE_NEW_MANIFEST_VERSIONS;
  if (typeof issueRaw === 'string' && issueRaw !== '') {
    try {
      const parsed = parseStrictJson(issueRaw);
      if (!Array.isArray(parsed)) return 'ISSUE_NEW invalid';
      issueNew = [];
      for (const item of parsed) {
        if (typeof item !== 'number' || !Number.isSafeInteger(item)) {
          return 'ISSUE_NEW invalid';
        }
        const entry = trustResult.config.versions.get(item);
        if (!entry || !entry.acceptExisting || entry.revoked) {
          return 'ISSUE_NEW unknown version';
        }
        issueNew.push(item);
      }
    } catch {
      return 'ISSUE_NEW invalid JSON';
    }
  }
  const rulesetVersion = parseIntEnv(env, 'RULESET_VERSION', 1);
  const generatorVersion = parseIntEnv(env, 'GENERATOR_VERSION', 1);
  const seedPoolVersion = parseIntEnv(env, 'SEED_POOL_VERSION', 1);
  const auditWindowDays = parseIntEnv(env, 'AUDIT_WINDOW_DAYS', 90);
  if (
    rulesetVersion === null ||
    generatorVersion === null ||
    seedPoolVersion === null ||
    auditWindowDays === null
  ) {
    return 'numeric config invalid';
  }
  return {
    trust: trustResult.config,
    issueNew,
    minManifestVersion,
    auditWindowDays,
    versions: {
      contestId: typeof env.CONTEST_ID === 'string' ? env.CONTEST_ID : 'CQ-WPX',
      modeId: typeof env.MODE_ID === 'string' ? env.MODE_ID : 'run',
      difficultyId:
        typeof env.DIFFICULTY_ID === 'string' ? env.DIFFICULTY_ID : 'standard',
      rulesetVersion,
      contentVersion:
        typeof env.CONTENT_VERSION === 'string'
          ? env.CONTENT_VERSION
          : '2026-12-15.v1',
      generatorVersion,
      seedPoolVersion,
    },
  };
}

function ingestAppConfig(config: IngestConfig): AppConfig {
  // Minimal AppConfig-compatible view used by trust helpers (only trust/min/timing/
  // audit fields are read by loadManifestDocument).
  return {
    trust: config.trust,
    issueNewManifestVersions: config.issueNew,
    minManifestVersion: config.minManifestVersion,
    auditWindowDays: config.auditWindowDays,
    startGraceMs: 60_000,
    submitGraceMs: 30_000,
    clockToleranceMs: 5_000,
    versions: { ...config.versions, durationSeconds: 1800 },
  } as AppConfig;
}

interface IngestItem {
  seed: number;
  stationContinent: Continent;
  variantNonce: string;
  contestId: string;
  modeId: string;
  difficultyId: string;
  rulesetVersion: number;
  contentVersion: string;
  generatorVersion: number;
  seedPoolVersion: number;
  manifestVersion: number;
  packHash: string;
  packObjectKey: string;
  packLength: number;
  maxScore: number;
  qualityJson: string;
  pickRank: number;
  questionSeed: number;
  audioSeed: number;
}

function isInt(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value);
}

function parseBatchItem(
  raw: unknown,
  batchManifestVersion: number,
  config: IngestConfig,
): IngestItem {
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'item must be object',
    });
  }
  const item = raw as Record<string, unknown>;
  try {
    assertExactKeys(
      item,
      [
        'seed',
        'stationContinent',
        'variantNonce',
        'contestId',
        'modeId',
        'difficultyId',
        'rulesetVersion',
        'contentVersion',
        'generatorVersion',
        'seedPoolVersion',
        'manifestVersion',
        'packHash',
        'packObjectKey',
        'packLength',
        'maxScore',
        'qualityJson',
        'pickRank',
        'questionSeed',
        'audioSeed',
      ],
      [
        'seed',
        'stationContinent',
        'variantNonce',
        'contestId',
        'modeId',
        'difficultyId',
        'rulesetVersion',
        'contentVersion',
        'generatorVersion',
        'seedPoolVersion',
        'packHash',
        'packObjectKey',
        'packLength',
        'maxScore',
        'qualityJson',
        'pickRank',
        'questionSeed',
        'audioSeed',
      ],
    );
  } catch {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'item fields invalid',
    });
  }
  const manifestVersion = item.manifestVersion ?? batchManifestVersion;
  if (!isInt(manifestVersion) || manifestVersion !== batchManifestVersion) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'item manifestVersion mismatch',
    });
  }
  if (!isInt(item.seed) || item.seed < 0) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'seed invalid',
    });
  }
  const stationContinent = item.stationContinent;
  if (
    typeof stationContinent !== 'string' ||
    !(CONTINENTS as readonly string[]).includes(stationContinent)
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'continent invalid',
    });
  }
  if (
    typeof item.variantNonce !== 'string' ||
    !HEX32_RE.test(item.variantNonce)
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'nonce invalid',
    });
  }
  const v = config.versions;
  if (
    item.contestId !== v.contestId ||
    item.modeId !== v.modeId ||
    item.difficultyId !== v.difficultyId ||
    item.rulesetVersion !== v.rulesetVersion ||
    item.contentVersion !== v.contentVersion ||
    item.generatorVersion !== v.generatorVersion ||
    item.seedPoolVersion !== v.seedPoolVersion
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'version mismatch',
    });
  }
  if (typeof item.packHash !== 'string' || !HEX64_RE.test(item.packHash)) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'packHash invalid',
    });
  }
  if (
    typeof item.packObjectKey !== 'string' ||
    !item.packObjectKey.startsWith(PACK_OBJECT_PREFIX) ||
    !HEX64_RE.test(item.packObjectKey.slice(PACK_OBJECT_PREFIX.length))
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'packObjectKey invalid',
    });
  }
  if (!isInt(item.packLength) || item.packLength < 1) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'packLength invalid',
    });
  }
  if (!isInt(item.maxScore) || item.maxScore < 1) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'maxScore invalid',
    });
  }
  if (!isInt(item.pickRank) || item.pickRank === 0) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'pickRank invalid',
    });
  }
  if (
    !isInt(item.questionSeed) ||
    item.questionSeed < 0 ||
    !isInt(item.audioSeed) ||
    item.audioSeed < 0
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'seed values invalid',
    });
  }
  let qualityJson: string;
  if (typeof item.qualityJson === 'string') {
    qualityJson = item.qualityJson;
  } else if (
    item.qualityJson !== null &&
    typeof item.qualityJson === 'object' &&
    !Array.isArray(item.qualityJson)
  ) {
    qualityJson = JSON.stringify(item.qualityJson);
  } else {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'qualityJson invalid',
    });
  }
  if (qualityJson.length > 8192) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'qualityJson too long',
    });
  }
  return {
    seed: item.seed,
    stationContinent: stationContinent as Continent,
    variantNonce: item.variantNonce,
    contestId: item.contestId as string,
    modeId: item.modeId as string,
    difficultyId: item.difficultyId as string,
    rulesetVersion: item.rulesetVersion as number,
    contentVersion: item.contentVersion as string,
    generatorVersion: item.generatorVersion as number,
    seedPoolVersion: item.seedPoolVersion as number,
    manifestVersion,
    packHash: item.packHash,
    packObjectKey: item.packObjectKey,
    packLength: item.packLength,
    maxScore: item.maxScore,
    qualityJson,
    pickRank: item.pickRank,
    questionSeed: item.questionSeed,
    audioSeed: item.audioSeed,
  };
}

export interface IngestDeps {
  clock?: Clock;
}

export function createIngestWorker(deps: IngestDeps = {}) {
  const clock = deps.clock ?? systemClock;
  const trustRuntime: TrustRuntime = {
    packs: null as unknown as R2Bucket,
    verifyCache: new Map<string, boolean>(),
    packCache: new Map<string, { pack: unknown }>(),
  };
  let boundPacks: R2Bucket | null = null;

  const fetchHandler = async (
    request: Request,
    env: IngestEnv,
  ): Promise<Response> => {
    const now = clock.now();
    let response: Response;
    try {
      response = await handleIngest(request, env, now, trustRuntime, () => {
        if (boundPacks !== env.LEADERBOARD_PACKS) {
          boundPacks = env.LEADERBOARD_PACKS;
          trustRuntime.packs = env.LEADERBOARD_PACKS;
          trustRuntime.verifyCache.clear();
          trustRuntime.packCache.clear();
        }
      });
    } catch (err) {
      if (err instanceof ProblemError) {
        response = problemFromError(err);
      } else {
        response = problem(500, 'internal_error');
      }
    }
    if (!response.headers.has('cache-control')) {
      response.headers.set('cache-control', 'no-store');
    }
    response.headers.set('x-content-type-options', 'nosniff');
    response.headers.set('referrer-policy', 'no-referrer');
    return response;
  };

  return { fetch: fetchHandler };
}

async function handleIngest(
  request: Request,
  env: IngestEnv,
  now: number,
  trustRuntime: TrustRuntime,
  bindPacks: () => void,
): Promise<Response> {
  const url = new URL(request.url);
  if (
    url.pathname !== '/api/lb/ingest/v1/seed-pool/batches' ||
    url.search.length > 0 ||
    request.method.toUpperCase() !== 'POST'
  ) {
    // All other routes/tables/methods are rejected uniformly.
    throw new ProblemError(404, 'not_found');
  }
  if (!env.LEADERBOARD_DB || !env.LEADERBOARD_PACKS) {
    throw new ProblemError(503, 'service_unavailable');
  }
  const expectedToken = env.INGEST_TOKEN;
  if (typeof expectedToken !== 'string' || expectedToken.length < 16) {
    throw new ProblemError(503, 'service_unavailable');
  }
  const auth = request.headers.get('authorization');
  const match = auth ? /^Bearer (.+)$/.exec(auth.trim()) : null;
  if (!match || !timingSafeEqualString(match[1] ?? '', expectedToken)) {
    throw new ProblemError(401, 'unauthorized');
  }
  const config = parseIngestConfig(env as Record<string, unknown>);
  if (typeof config === 'string') {
    throw new ProblemError(503, 'service_unavailable');
  }
  bindPacks();
  const body = await readJsonObject(request, {
    maxBytes: 262_144,
    maxStringChars: 8192,
  });
  assertExactKeys(
    body,
    ['batchId', 'poolEpoch', 'manifestVersion', 'items', 'createdAt'],
    ['batchId', 'poolEpoch', 'manifestVersion', 'items'],
  );
  if (
    typeof body.batchId !== 'string' ||
    !/^[A-Za-z0-9._:-]{1,128}$/.test(body.batchId)
  ) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'batchId invalid',
    });
  }
  if (!isInt(body.poolEpoch) || body.poolEpoch < 1) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'poolEpoch invalid',
    });
  }
  if (!isInt(body.manifestVersion) || body.manifestVersion < 1) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'manifestVersion invalid',
    });
  }
  if (body.createdAt !== undefined && !isInt(body.createdAt)) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'createdAt invalid',
    });
  }
  if (!Array.isArray(body.items) || body.items.length !== 6) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'items must contain exactly 6 variants',
    });
  }
  const manifestVersion = body.manifestVersion;
  if (!config.issueNew.includes(manifestVersion)) {
    throw new ProblemError(503, 'manifest_untrusted', {
      detail: 'manifestVersion not in issue_new',
    });
  }
  const doc = await loadManifestDocument(
    trustRuntime,
    ingestAppConfig(config),
    manifestVersion,
    'new',
    now,
  );
  if (!doc.ok) {
    throw new ProblemError(
      503,
      doc.code === 'manifest_untrusted'
        ? 'manifest_untrusted'
        : 'not_committed',
    );
  }
  const items = body.items.map((raw) =>
    parseBatchItem(raw, manifestVersion, config),
  );
  const seed = items[0]?.seed;
  const continents = new Set<string>();
  const packHashes = new Set<string>();
  const pickRanks = new Set<number>();
  for (const item of items) {
    if (item.seed !== seed) {
      throw new ProblemError(400, 'invalid_ingest_batch', {
        detail: 'all variants must share one seed',
      });
    }
    if (packHashes.has(item.packHash)) {
      throw new ProblemError(409, 'duplicate_pack_hash');
    }
    packHashes.add(item.packHash);
    if (pickRanks.has(item.pickRank)) {
      throw new ProblemError(409, 'duplicate_pick_rank');
    }
    pickRanks.add(item.pickRank);
    if (continents.has(item.stationContinent)) {
      throw new ProblemError(400, 'invalid_ingest_batch', {
        detail: 'duplicate continent',
      });
    }
    continents.add(item.stationContinent);
  }
  if (continents.size !== 6) {
    throw new ProblemError(400, 'invalid_ingest_batch', {
      detail: 'missing continent variant',
    });
  }
  // Manifest entry verification + pack bytes integrity.
  const entries = new Map(
    doc.manifest.entries.map((entry) => [entry.packHash, entry]),
  );
  for (const item of items) {
    const entry = entries.get(item.packHash);
    if (
      !entry ||
      entry.objectKey !== item.packObjectKey ||
      entry.length !== item.packLength ||
      entry.maxScore !== item.maxScore ||
      entry.stationContinent !== item.stationContinent ||
      entry.variantNonce !== item.variantNonce
    ) {
      throw new ProblemError(400, 'invalid_ingest_batch', {
        detail: 'manifest entry mismatch',
      });
    }
    let object: Awaited<ReturnType<R2Bucket['get']>>;
    try {
      object = await env.LEADERBOARD_PACKS.get(item.packObjectKey);
    } catch {
      throw new ProblemError(503, 'not_committed');
    }
    if (!object) {
      throw new ProblemError(503, 'pack_integrity_failed', {
        detail: 'pack object missing',
      });
    }
    const bytes = new Uint8Array(await object.arrayBuffer());
    const objectHash = await sha256Hex(bytes);
    if (item.packObjectKey !== `${PACK_OBJECT_PREFIX}${objectHash}`) {
      throw new ProblemError(503, 'pack_integrity_failed');
    }
    const decoded = decodePackBytes(bytes);
    if (!decoded.ok) {
      throw new ProblemError(503, 'pack_integrity_failed');
    }
    const pack: Pack = decoded.pack;
    const canonical = await packHashOf(pack);
    if (canonical !== item.packHash) {
      throw new ProblemError(503, 'pack_integrity_failed');
    }
    const metaError = validatePackMetadata(pack, {
      contestId: item.contestId,
      modeId: item.modeId,
      difficultyId: item.difficultyId,
      rulesetVersion: item.rulesetVersion,
      contentVersion: item.contentVersion,
      generatorVersion: item.generatorVersion,
      seedPoolVersion: item.seedPoolVersion,
      stationContinent: item.stationContinent,
      variantNonce: item.variantNonce,
      packLength: item.packLength,
      maxScore: item.maxScore,
    });
    if (metaError !== null) {
      throw new ProblemError(503, 'pack_integrity_failed');
    }
  }
  // Idempotent batch retry.
  const existingBatch = await dbFirst<{ batch_id: string }>(
    env.LEADERBOARD_DB,
    'SELECT batch_id FROM seed_pool_batches WHERE batch_id = ?',
    body.batchId,
  );
  if (existingBatch) {
    return jsonResponse(
      {
        batchId: body.batchId,
        status: 'duplicate',
        inserted: 0,
        poolEpoch: body.poolEpoch,
        manifestVersion,
      },
      200,
    );
  }
  // Uniqueness includes history: seed_pool, tickets, ledger_issued_packs.
  const hashList = items.map((i) => i.packHash);
  const hashPlaceholders = hashList.map(() => '?').join(', ');
  const existingPack = await dbFirst<{ pack_hash: string }>(
    env.LEADERBOARD_DB,
    `SELECT pack_hash FROM seed_pool WHERE pack_hash IN (${hashPlaceholders})
     UNION ALL
     SELECT pack_hash FROM tickets WHERE pack_hash IN (${hashPlaceholders})
     UNION ALL
     SELECT pack_hash FROM ledger_issued_packs WHERE pack_hash IN (${hashPlaceholders})
     LIMIT 1`,
    ...hashList,
    ...hashList,
    ...hashList,
  );
  if (existingPack) {
    throw new ProblemError(409, 'duplicate_pack_hash');
  }
  const rankPlaceholders = items.map(() => '?').join(', ');
  const existingRank = await dbFirst<{ pick_rank: number }>(
    env.LEADERBOARD_DB,
    `SELECT pick_rank FROM seed_pool WHERE pick_rank IN (${rankPlaceholders}) LIMIT 1`,
    ...items.map((i) => i.pickRank),
  );
  if (existingRank) {
    throw new ProblemError(409, 'duplicate_pick_rank');
  }
  const createdAt = typeof body.createdAt === 'number' ? body.createdAt : now;
  const digest = await sha256Hex(
    JSON.stringify({ batchId: body.batchId, items }),
  );
  const statements = items.map((item) =>
    stmt(
      `INSERT INTO seed_pool (
         seed, pool_epoch, station_continent, variant_nonce, contest_id, mode_id, difficulty_id,
         ruleset_version, content_version, generator_version, seed_pool_version, manifest_version,
         pack_hash, pack_object_key, pack_length, question_seed, audio_seed, quality_json,
         max_score, pick_rank, status, created_at
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'available', ?)`,
      item.seed,
      body.poolEpoch,
      item.stationContinent,
      item.variantNonce,
      item.contestId,
      item.modeId,
      item.difficultyId,
      item.rulesetVersion,
      item.contentVersion,
      item.generatorVersion,
      item.seedPoolVersion,
      item.manifestVersion,
      item.packHash,
      item.packObjectKey,
      item.packLength,
      item.questionSeed,
      item.audioSeed,
      item.qualityJson,
      item.maxScore,
      item.pickRank,
      createdAt,
    ),
  );
  statements.push(
    stmt(
      `INSERT INTO seed_pool_batches (batch_id, pool_epoch, manifest_version, item_count, digest, actor, created_at)
       VALUES (?, ?, ?, ?, ?, 'ingest', ?)`,
      body.batchId,
      body.poolEpoch,
      manifestVersion,
      items.length,
      digest,
      now,
    ),
  );
  try {
    await dbBatch(env.LEADERBOARD_DB, statements);
  } catch (err) {
    const message = err instanceof Error ? err.message : '';
    if (/pack_hash/i.test(message)) {
      throw new ProblemError(409, 'duplicate_pack_hash');
    }
    if (/pick_rank/i.test(message)) {
      throw new ProblemError(409, 'duplicate_pick_rank');
    }
    throw new ProblemError(409, 'seed_pool_conflict');
  }
  return jsonResponse(
    {
      batchId: body.batchId,
      status: 'inserted',
      inserted: items.length,
      poolEpoch: body.poolEpoch,
      manifestVersion,
    },
    201,
  );
}

function defaultFetch(
  request: Request,
  env: IngestEnv,
  _ctx?: unknown,
): Promise<Response> {
  return createIngestWorker().fetch(request, env);
}

export default {
  fetch: defaultFetch,
};
