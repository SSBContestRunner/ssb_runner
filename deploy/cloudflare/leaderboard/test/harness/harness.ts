// Test harness: node:sqlite D1, in-memory R2, fixed clock, external log memory
// adapters, fixture seeding, synthetic signed packs/manifests and admin JWT helpers.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

import { createWorker, type WorkerDeps } from '../../src/app.ts';
import { dbRun } from '../../src/db/client.ts';
import { applyMigrations } from '../../src/db/migrate.ts';
import {
  createMemoryExternal,
  type MemoryIssueLedger,
  type MemorySecurityLog,
  type MemorySettlementLog,
} from '../../src/external/memory.ts';
import type { Clock, LogFields } from '../../src/http/context.ts';
import {
  MemoryPublicCache,
  type TurnstileVerifier,
} from '../../src/http/runtime.ts';
import { solvePoW } from '../../src/identity/pow.ts';
import {
  type Continent,
  DOMAIN_MANIFEST,
} from '../../src/protocol/constants.ts';
import {
  base64UrlEncode,
  randomHex,
  sha256Hex,
} from '../../src/protocol/crypto.ts';
import { domainBytes } from '../../src/protocol/lbc1.ts';
import {
  computeMaxScore,
  encodePack,
  type Pack,
  packHashOf,
  packToMap,
} from '../../src/protocol/pack.ts';
import type { ManifestEntry } from '../../src/trust/manifest.ts';
import type { LeaderboardEnv, WorkerHandler } from '../../src/types.ts';
import { loadFixtures, type ManifestFixture, TEST_NOW } from './fixtures.ts';
import { MemoryR2 } from './memory-r2.ts';
import { SqliteD1 } from './sqlite-d1.ts';

export const TEST_SERVER_SECRET =
  'test-server-secret-0123456789abcdef0123456789abcdef';

export class TestClock implements Clock {
  nowMs: number;
  constructor(nowMs: number) {
    this.nowMs = nowMs;
  }
  now(): number {
    return this.nowMs;
  }
  set(ms: number): void {
    this.nowMs = ms;
  }
  advance(ms: number): void {
    this.nowMs += ms;
  }
}

export interface TestAuth {
  token?: string;
  session?: string;
  csrf?: string;
}

export interface RequestOptions {
  body?: unknown;
  rawBody?: string;
  headers?: Record<string, string>;
  auth?: TestAuth | null;
  origin?: string | null;
  contentType?: string | null;
  contentLength?: number | null;
  ip?: string;
  asn?: string;
}

export interface RegisterResult {
  status: number;
  body: Record<string, any>;
  auth: TestAuth;
  rawResponse: Response;
}

export interface HarnessOptions {
  hostMode?: 'web' | 'desktop';
  difficultyBits?: number;
  vars?: Record<string, string>;
  turnstile?: TurnstileVerifier;
  clockMs?: number;
}

export interface SyntheticManifestResult {
  version: number;
  entries: ManifestEntry[];
  packs: Pack[];
  keyId: string;
}

const WEB_ORIGIN = 'https://app.ssbrunner.com';
const ISSUE_VERSION_DEFAULT = 1;

interface StoredManifest {
  manifest: ManifestFixture;
  raw: string;
}

export class TestHarness {
  readonly db: SqliteD1;
  readonly buckets: {
    packs: MemoryR2;
    details: MemoryR2;
    ledger: MemoryR2;
    security: MemoryR2;
    settlement: MemoryR2;
    archive: MemoryR2;
  };
  readonly external: {
    issueLedger: MemoryIssueLedger;
    securityLog: MemorySecurityLog;
    settlementLog: MemorySettlementLog;
  };
  readonly clock: TestClock;
  readonly logs: LogFields[];
  readonly incidents: string[];
  readonly cache: MemoryPublicCache;
  readonly env: LeaderboardEnv;
  readonly worker: WorkerHandler;
  readonly adminPrivateKey: CryptoKey;
  readonly adminPublicKey: CryptoKey;
  readonly adminPublicKeyB64: string;
  readonly hostMode: 'web' | 'desktop';
  readonly difficultyBits: number;
  readonly manifests = new Map<number, StoredManifest>();
  readonly packsByHash = new Map<string, Pack>();
  readonly trustVersions: Record<string, any>;
  issueNewVersions: number[];
  private nextPickRank = 1;
  private nextSeed = 1000;
  private syntheticVersionCounter = 1;

  private constructor(args: {
    db: SqliteD1;
    buckets: TestHarness['buckets'];
    external: TestHarness['external'];
    clock: TestClock;
    logs: LogFields[];
    incidents: string[];
    cache: MemoryPublicCache;
    env: LeaderboardEnv;
    worker: WorkerHandler;
    adminPrivateKey: CryptoKey;
    adminPublicKey: CryptoKey;
    adminPublicKeyB64: string;
    hostMode: 'web' | 'desktop';
    difficultyBits: number;
    trustVersions: Record<string, any>;
    issueNewVersions: number[];
  }) {
    this.db = args.db;
    this.buckets = args.buckets;
    this.external = args.external;
    this.clock = args.clock;
    this.logs = args.logs;
    this.incidents = args.incidents;
    this.cache = args.cache;
    this.env = args.env;
    this.worker = args.worker;
    this.adminPrivateKey = args.adminPrivateKey;
    this.adminPublicKey = args.adminPublicKey;
    this.adminPublicKeyB64 = args.adminPublicKeyB64;
    this.hostMode = args.hostMode;
    this.difficultyBits = args.difficultyBits;
    this.trustVersions = args.trustVersions;
    this.issueNewVersions = args.issueNewVersions;
  }

  static async create(options: HarnessOptions = {}): Promise<TestHarness> {
    const fixtures = loadFixtures();
    const db = new SqliteD1();
    await applyMigrations(db);
    const buckets = {
      packs: new MemoryR2(),
      details: new MemoryR2(),
      ledger: new MemoryR2(),
      security: new MemoryR2(),
      settlement: new MemoryR2(),
      archive: new MemoryR2(),
    };
    const external = createMemoryExternal();
    const clock = new TestClock(options.clockMs ?? TEST_NOW);
    const logs: LogFields[] = [];
    const incidents: string[] = [];
    const cache = new MemoryPublicCache(clock, 512);
    const hostMode = options.hostMode ?? 'web';
    const difficultyBits = options.difficultyBits ?? 0;

    // Seed fixture manifest v1 + pack objects.
    buckets.packs.faults.failNextGet = false;
    await buckets.packs.put('manifests/v1.json', fixtures.manifestText);
    for (const entry of fixtures.manifest.entries) {
      if (entry.packHash === fixtures.vectors.packs.hashes.small.packHash) {
        await buckets.packs.put(entry.objectKey, fixtures.packSmallBytes);
      } else if (
        entry.packHash === fixtures.vectors.packs.hashes.legacy.packHash
      ) {
        await buckets.packs.put(entry.objectKey, fixtures.packLegacyBytes);
      }
    }
    const adminKeyPair = (await crypto.subtle.generateKey(
      { name: 'Ed25519' },
      true,
      ['sign', 'verify'],
    )) as CryptoKeyPair;
    const adminPublicRaw = new Uint8Array(
      await crypto.subtle.exportKey('raw', adminKeyPair.publicKey),
    );
    const adminPublicKeyB64 = base64UrlEncode(adminPublicRaw);

    const trustVersions: Record<string, any> = {};
    for (const [version, entry] of Object.entries(fixtures.trust.versions)) {
      trustVersions[version] = { ...entry };
    }
    const issueNewVersions = [ISSUE_VERSION_DEFAULT];
    const vars: Record<string, string> = {
      HOST_MODE: hostMode,
      ALLOWED_ORIGINS: hostMode === 'web' ? WEB_ORIGIN : '',
      MANIFEST_TRUST: JSON.stringify({
        minManifestVersion: fixtures.trust.minManifestVersion,
        versions: trustVersions,
      }),
      ISSUE_NEW_MANIFEST_VERSIONS: JSON.stringify(issueNewVersions),
      MIN_MANIFEST_VERSION: String(fixtures.trust.minManifestVersion),
      START_GRACE_MS: '60000',
      SUBMIT_GRACE_MS: '30000',
      CLOCK_TOLERANCE_MS: '5000',
      RESERVATION_TTL_MS: '120000',
      TOKEN_TTL_DAYS: '90',
      TOKEN_IDLE_DAYS: '30',
      DETAILS_RETENTION_DAYS: '90',
      AUDIT_WINDOW_DAYS: '90',
      CONSENT_VERSION: '2026-12-15',
      MALFORMED_ATTEMPT_LIMIT: '3',
      PAYLOAD_MAX_BYTES: '262144',
      RAW_FIELD_MAX_CHARS: '16',
      ENABLE_REGISTRATION: 'true',
      ENABLE_ISSUE: 'true',
      ENABLE_SUBMIT: 'true',
      ENABLE_PUBLIC_LEADERBOARD: 'true',
      READONLY_MODE: 'false',
      TURNSTILE_REQUIRED: 'false',
      POW_DIFFICULTY_BITS: String(difficultyBits),
      POW_TTL_MS: '300000',
      DAILY_QUOTA: '3',
      NEW_ACCOUNT_QUOTA: '1',
      REGISTER_DAILY_BUDGET: '1000',
      BUDGET_DAU: '150',
      AVAILABLE_RESERVE_DIVISOR: '1',
      BUDGET_PARTITION_CAPS: '{}',
      SUPPLY_DEFAULT_DAILY_CONSUMPTION: '1',
      RATE_LIMITS: '{}',
      RISK_CONFIG: '{}',
      TOMBSTONE_KEY_VERSION: '1',
      CONTEST_ID: 'CQ-WPX',
      MODE_ID: 'run',
      DIFFICULTY_ID: 'standard',
      DURATION_SECONDS: '1800',
      RULESET_VERSION: '1',
      CONTENT_VERSION: '2026-12-15.v1',
      GENERATOR_VERSION: '1',
      SEED_POOL_VERSION: '1',
      ADMIN_ACCESS_PUBLIC_KEY: adminPublicKeyB64,
      ADMIN_ACCESS_ISS: 'https://access.test.invalid',
      ADMIN_ACCESS_AUD: 'test-aud',
      ...(options.vars ?? {}),
    };
    const env: LeaderboardEnv = {
      ...vars,
      LEADERBOARD_DB: db,
      LEADERBOARD_PACKS: buckets.packs,
      LEADERBOARD_DETAILS: buckets.details,
      LEADERBOARD_LEDGER: buckets.ledger,
      LEADERBOARD_SECURITY_LOG: buckets.security,
      LEADERBOARD_SETTLEMENT_LOG: buckets.settlement,
      LEADERBOARD_ARCHIVE: buckets.archive,
      LB_SERVER_SECRET: options.vars?.LB_SERVER_SECRET ?? TEST_SERVER_SECRET,
      TURNSTILE_SECRET: 'test-turnstile-secret',
    };
    const workerDeps: WorkerDeps = {
      clock,
      logger: (fields) => logs.push(fields),
      turnstile: options.turnstile,
      cache,
      external: {
        issueLedger: external.issueLedger,
        securityLog: external.securityLog,
        settlementLog: external.settlementLog,
      },
      onIntegrityIncident: (kind) => incidents.push(kind),
    };
    void buckets; // referenced via env
    const worker = createWorker(workerDeps);
    const harness = new TestHarness({
      db,
      buckets,
      external,
      clock,
      logs,
      incidents,
      cache,
      env,
      worker,
      adminPrivateKey: adminKeyPair.privateKey,
      adminPublicKey: adminKeyPair.publicKey,
      adminPublicKeyB64,
      hostMode,
      difficultyBits,
      trustVersions,
      issueNewVersions,
    });
    harness.manifests.set(1, {
      manifest: fixtures.manifest,
      raw: fixtures.manifestText,
    });
    harness.packsByHash.set(
      fixtures.vectors.packs.hashes.small.packHash,
      fixtures.vectors.packs.small as Pack,
    );
    harness.packsByHash.set(
      fixtures.vectors.packs.hashes.legacy.packHash,
      fixtures.vectors.packs.legacy as Pack,
    );
    return harness;
  }

  setVar(key: string, value: string): void {
    this.env[key] = value;
  }

  async request(
    method: string,
    urlPath: string,
    options: RequestOptions = {},
  ): Promise<Response> {
    const headers = new Headers();
    let bodyInit: BodyInit | undefined;
    if (options.body !== undefined || options.rawBody !== undefined) {
      const raw =
        options.rawBody !== undefined
          ? options.rawBody
          : JSON.stringify(options.body);
      bodyInit = raw;
      const contentType =
        options.contentType === undefined
          ? 'application/json'
          : options.contentType;
      if (contentType !== null) headers.set('content-type', contentType);
      const length =
        options.contentLength === undefined
          ? Buffer.byteLength(raw)
          : options.contentLength;
      if (length !== null) headers.set('content-length', String(length));
    }
    if (options.origin !== undefined) {
      if (options.origin !== null) headers.set('origin', options.origin);
    } else if (this.hostMode === 'web') {
      headers.set('origin', WEB_ORIGIN);
    }
    if (options.auth) {
      if (options.auth.token) {
        headers.set('authorization', `Bearer ${options.auth.token}`);
      }
      if (options.auth.session) {
        const cookieParts = [`__Host-lb_session=${options.auth.session}`];
        if (options.auth.csrf) cookieParts.push(`lb_csrf=${options.auth.csrf}`);
        headers.set('cookie', cookieParts.join('; '));
        if (options.auth.csrf && !options.headers?.['x-csrf-token']) {
          headers.set('x-csrf-token', options.auth.csrf);
        }
      }
    }
    headers.set('cf-connecting-ip', options.ip ?? '203.0.113.10');
    headers.set('cf-asn', options.asn ?? '64512');
    for (const [key, value] of Object.entries(options.headers ?? {})) {
      headers.set(key, value);
    }
    const request = new Request(`https://app.ssbrunner.com${urlPath}`, {
      method,
      headers,
      body: bodyInit,
    });
    return this.worker.fetch(request, this.env, {
      waitUntil: () => {},
      passThroughOnException: () => {},
    });
  }

  async json(
    method: string,
    urlPath: string,
    body?: unknown,
    options: RequestOptions = {},
  ): Promise<{ status: number; body: any; response: Response }> {
    const response = await this.request(method, urlPath, {
      ...options,
      body: options.rawBody !== undefined ? undefined : body,
    });
    let parsed: any = null;
    const text = await response.text();
    if (text.length > 0) {
      try {
        parsed = JSON.parse(text);
      } catch {
        parsed = text;
      }
    }
    return { status: response.status, body: parsed, response };
  }

  extractCookies(response: Response): TestAuth {
    const result: TestAuth = {};
    const getSetCookie = (
      response.headers as unknown as { getSetCookie?: () => string[] }
    ).getSetCookie;
    const cookies =
      typeof getSetCookie === 'function'
        ? getSetCookie.call(response.headers)
        : (response.headers.get('set-cookie') ?? '')
            .split(/,(?=\s*\w+=)/)
            .filter((s) => s.length > 0);
    for (const cookie of cookies) {
      const first = cookie.split(';')[0] ?? '';
      const idx = first.indexOf('=');
      if (idx < 0) continue;
      const name = first.slice(0, idx).trim();
      const value = first.slice(idx + 1).trim();
      if (name === '__Host-lb_session' && value.length > 0)
        result.session = value;
      if (name === 'lb_csrf' && value.length > 0) result.csrf = value;
    }
    return result;
  }

  async register(
    callsign: string,
    options: {
      purpose?: 'standard' | 'claim';
      ip?: string;
      turnstileToken?: string;
      challengePurpose?: 'standard' | 'claim';
      origin?: string | null;
    } = {},
  ): Promise<RegisterResult> {
    const purpose = options.purpose ?? 'standard';
    const challengeRes = await this.json(
      'POST',
      '/api/lb/v1/players/challenge',
      { purpose: options.challengePurpose ?? purpose },
      { ip: options.ip, origin: options.origin },
    );
    if (challengeRes.status !== 200) {
      return {
        status: challengeRes.status,
        body: challengeRes.body,
        auth: {},
        rawResponse: challengeRes.response,
      };
    }
    const { challenge, difficultyBits } = challengeRes.body;
    const powNonce = await solvePoW(challenge, difficultyBits);
    if (powNonce === null) throw new Error('failed to solve pow');
    const body: Record<string, unknown> = {
      callsign,
      challenge,
      powNonce,
    };
    if (purpose !== 'standard') body.purpose = purpose;
    if (options.turnstileToken !== undefined) {
      body.turnstileToken = options.turnstileToken;
    }
    const res = await this.json('POST', '/api/lb/v1/players', body, {
      ip: options.ip,
      origin: options.origin,
    });
    const cookies = this.extractCookies(res.response);
    const auth: TestAuth = {};
    if (this.hostMode === 'web') {
      if (cookies.session) auth.session = cookies.session;
      if (cookies.csrf) auth.csrf = cookies.csrf;
    } else if (typeof res.body?.token === 'string') {
      auth.token = res.body.token;
    }
    return {
      status: res.status,
      body: res.body,
      auth,
      rawResponse: res.response,
    };
  }

  async consent(auth: TestAuth): Promise<Response> {
    return (
      await this.json(
        'POST',
        '/api/lb/v1/me/consent',
        { consentVersion: '2026-12-15' },
        { auth },
      )
    ).response;
  }

  authFromToken(token: string): TestAuth {
    return { token };
  }

  authFromCookies(
    session: string | undefined,
    csrf: string | undefined,
  ): TestAuth {
    return { session, csrf };
  }

  async adminJwt(
    sub: string,
    options: {
      iss?: string;
      aud?: string;
      expOffsetSec?: number;
      alg?: string;
    } = {},
  ): Promise<string> {
    const header = { alg: options.alg ?? 'EdDSA', typ: 'JWT' };
    const nowSec = Math.floor(this.clock.now() / 1000);
    const payload = {
      sub,
      iss: options.iss ?? String(this.env.ADMIN_ACCESS_ISS),
      aud: options.aud ?? String(this.env.ADMIN_ACCESS_AUD),
      iat: nowSec,
      exp: nowSec + (options.expOffsetSec ?? 3600),
    };
    const enc = (obj: unknown) =>
      base64UrlEncode(new TextEncoder().encode(JSON.stringify(obj)));
    const signingInput = `${enc(header)}.${enc(payload)}`;
    const sig = await crypto.subtle.sign(
      { name: 'Ed25519' },
      this.adminPrivateKey,
      new TextEncoder().encode(signingInput),
    );
    return `${signingInput}.${base64UrlEncode(new Uint8Array(sig))}`;
  }

  async adminHeaders(
    sub: string,
    options: { iss?: string; aud?: string; expOffsetSec?: number } = {},
  ): Promise<Record<string, string>> {
    return {
      'cf-access-jwt-assertion': await this.adminJwt(sub, options),
    };
  }

  /** Inserts available seed_pool rows for the fixture manifest v1. */
  async seedFixturePool(
    options: { continents?: string[]; count?: number } = {},
  ): Promise<
    Array<{
      entry: ManifestEntry;
      manifestVersion: number;
      pickRank: number;
      seed: number;
    }>
  > {
    const stored = this.manifests.get(1);
    if (!stored) throw new Error('fixture manifest missing');
    const out: Array<{
      entry: ManifestEntry;
      manifestVersion: number;
      pickRank: number;
      seed: number;
    }> = [];
    let inserted = 0;
    for (const entry of stored.manifest.entries) {
      if (
        options.continents &&
        !options.continents.includes(entry.stationContinent)
      ) {
        continue;
      }
      if (options.count !== undefined && inserted >= options.count) break;
      const pickRank = this.nextPickRank++;
      const seed = this.nextSeed++;
      await this.insertSeedPoolRow({
        entry: entry as ManifestEntry,
        manifestVersion: 1,
        pickRank,
        seed,
        poolEpoch: 1,
      });
      out.push({
        entry: entry as ManifestEntry,
        manifestVersion: 1,
        pickRank,
        seed,
      });
      inserted += 1;
    }
    return out;
  }

  async insertSeedPoolRow(args: {
    entry: ManifestEntry;
    manifestVersion: number;
    pickRank: number;
    seed: number;
    poolEpoch?: number;
    status?: string;
    createdAt?: number;
    questionSeed?: number;
    audioSeed?: number;
  }): Promise<void> {
    await dbRun(
      this.db,
      `INSERT INTO seed_pool (
         seed, pool_epoch, station_continent, variant_nonce, contest_id, mode_id, difficulty_id,
         ruleset_version, content_version, generator_version, seed_pool_version, manifest_version,
         pack_hash, pack_object_key, pack_length, question_seed, audio_seed, quality_json,
         max_score, pick_rank, status, created_at
       ) VALUES (?, ?, ?, ?, 'CQ-WPX', 'run', 'standard', 1, '2026-12-15.v1', 1, 1, ?, ?, ?, ?, ?, ?, '{}', ?, ?, ?, ?)`,
      args.seed,
      args.poolEpoch ?? 1,
      args.entry.stationContinent,
      args.entry.variantNonce,
      args.manifestVersion,
      args.entry.packHash,
      args.entry.objectKey,
      args.entry.length,
      args.questionSeed ?? 123456 + args.seed,
      args.audioSeed ?? 654321 + args.seed,
      args.entry.maxScore,
      args.pickRank,
      args.status ?? 'available',
      args.createdAt ?? this.clock.now(),
    );
  }

  /**
   * Creates a new signed manifest version with synthetic packs (variants of the small
   * fixture pack with unique variantNonce) and optionally seeds seed_pool rows.
   */
  async addSyntheticPacks(
    count: number,
    options: {
      version?: number;
      continent?: Continent;
      seedPool?: boolean;
      issueNew?: boolean;
      poolEpoch?: number;
    } = {},
  ): Promise<SyntheticManifestResult> {
    const continent = options.continent ?? 'AS';
    return this.addSyntheticPacksMixed(
      Array.from({ length: count }, () => continent),
      options,
    );
  }

  /** Creates one signed manifest containing packs for each continent in the list. */
  async addSyntheticPacksMixed(
    continentList: Continent[],
    options: {
      version?: number;
      seedPool?: boolean;
      issueNew?: boolean;
      poolEpoch?: number;
    } = {},
  ): Promise<SyntheticManifestResult> {
    const fixtures = loadFixtures();
    let version = options.version;
    if (version === undefined) {
      this.syntheticVersionCounter += 1;
      version = 1 + this.syntheticVersionCounter;
    }
    const keyPair = (await crypto.subtle.generateKey(
      { name: 'Ed25519' },
      true,
      ['sign', 'verify'],
    )) as CryptoKeyPair;
    const publicRaw = new Uint8Array(
      await crypto.subtle.exportKey('raw', keyPair.publicKey),
    );
    const publicKeyB64 = base64UrlEncode(publicRaw);
    const keyId = `test-lb-syn-${version}`;
    const entries: ManifestEntry[] = [];
    const packs: Pack[] = [];
    const basePack = fixtures.vectors.packs.small as Pack;
    for (const continent of continentList) {
      const variantNonce = randomHex(32);
      const pack: Pack = {
        ...basePack,
        stationContinent: continent,
        variantNonce,
        items: basePack.items.map((item) => ({ ...item })),
      };
      pack.maxScore = computeMaxScore(pack);
      const bytes = encodePack(pack);
      const objectHash = await sha256Hex(bytes);
      const objectKey = `packs/sha256/${objectHash}`;
      const packHash = await packHashOf(pack);
      await this.buckets.packs.put(objectKey, bytes);
      entries.push({
        packHash,
        objectKey,
        length: pack.packLength,
        maxScore: pack.maxScore,
        stationContinent: continent,
        variantNonce,
      });
      packs.push(pack);
      this.packsByHash.set(packHash, pack);
    }
    entries.sort((a, b) =>
      a.packHash < b.packHash ? -1 : a.packHash > b.packHash ? 1 : 0,
    );
    const manifestUnsigned = {
      alg: 'Ed25519',
      manifestVersion: version,
      issuedAt: TEST_NOW,
      expiresAt: fixtures.manifest.expiresAt,
      minManifestVersion: 1,
      entries: entries.map((entry) => ({
        packHash: entry.packHash,
        objectKey: entry.objectKey,
        length: entry.length,
        maxScore: entry.maxScore,
        stationContinent: entry.stationContinent,
        variantNonce: entry.variantNonce,
      })),
    };
    const canonical = domainBytes(DOMAIN_MANIFEST, manifestUnsigned);
    const signature = await crypto.subtle.sign(
      { name: 'Ed25519' },
      keyPair.privateKey,
      canonical as unknown as BufferSource,
    );
    const manifest = {
      ...manifestUnsigned,
      signature: base64UrlEncode(new Uint8Array(signature)),
    };
    const raw = JSON.stringify(manifest);
    await this.buckets.packs.put(`manifests/v${version}.json`, raw);
    this.manifests.set(version, {
      manifest: manifest as ManifestFixture,
      raw,
    });
    const issueNew = options.issueNew !== false;
    this.trustVersions[String(version)] = {
      keyId,
      alg: 'Ed25519',
      publicKey: publicKeyB64,
      acceptExisting: true,
      issueNew,
    };
    if (issueNew) {
      this.issueNewVersions = [version];
    }
    this.setVar(
      'MANIFEST_TRUST',
      JSON.stringify({
        minManifestVersion: Number(this.env.MIN_MANIFEST_VERSION),
        versions: this.trustVersions,
      }),
    );
    this.setVar(
      'ISSUE_NEW_MANIFEST_VERSIONS',
      JSON.stringify(this.issueNewVersions),
    );
    if (options.seedPool !== false) {
      for (const entry of entries) {
        await this.insertSeedPoolRow({
          entry,
          manifestVersion: version,
          pickRank: this.nextPickRank++,
          seed: this.nextSeed++,
          poolEpoch: options.poolEpoch ?? version,
        });
      }
    }
    return { version, entries, packs, keyId };
  }

  /** Ensures at least `count` available packs for the continent in current issueNew. */
  async ensureAvailablePacks(
    continent: Continent,
    count: number,
  ): Promise<void> {
    const placeholders = this.issueNewVersions.map(() => '?').join(', ');
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM seed_pool
         WHERE status = 'available' AND station_continent = ?
           AND contest_id = 'CQ-WPX' AND mode_id = 'run' AND difficulty_id = 'standard'
           AND ruleset_version = 1 AND content_version = '2026-12-15.v1'
           AND generator_version = 1 AND seed_pool_version = 1
           AND manifest_version IN (${placeholders})`,
      )
      .bind(continent, ...this.issueNewVersions)
      .first<{ cnt: number }>();
    const have = row?.cnt ?? 0;
    const target = Math.max(count, 20);
    if (have < target) {
      await this.addSyntheticPacks(target - have, {
        continent,
        seedPool: true,
      });
    }
  }

  /** Issues a ticket for an authenticated player and returns the parsed ticket view. */
  async issueTicket(
    auth: TestAuth,
    options: { issueAttemptId?: string; expectStatus?: number } = {},
  ): Promise<{ status: number; body: any; response: Response }> {
    const issueAttemptId = options.issueAttemptId ?? randomHex(32);
    return this.json(
      'POST',
      '/api/lb/v1/tickets',
      { issueAttemptId },
      { auth },
    );
  }

  /** Starts a ticket, advancing the clock to issuedAt + 1000ms first. */
  async startTicket(
    auth: TestAuth,
    ticket: { ticketId: string; issuedAt: number },
  ): Promise<{ status: number; body: any; response: Response }> {
    this.clock.set(Math.max(this.clock.now(), ticket.issuedAt + 1000));
    return this.json(
      'POST',
      `/api/lb/v1/tickets/${ticket.ticketId}/start`,
      {},
      { auth },
    );
  }

  /** Seeds pool rows and runs a full issue+start flow for the first available pack. */
  async issueAndStart(
    auth: TestAuth,
    manifestVersion = 1,
  ): Promise<{
    ticket: any;
    startedAt: number;
    issueStatus: number;
    startStatus: number;
    body: any;
  }> {
    const issued = await this.issueTicket(auth);
    if (issued.status !== 201) {
      return {
        ticket: null,
        startedAt: 0,
        issueStatus: issued.status,
        startStatus: 0,
        body: issued.body,
      };
    }
    const ticket = issued.body;
    const started = await this.startTicket(auth, ticket);
    void manifestVersion;
    return {
      ticket,
      startedAt: started.body?.startedAt ?? 0,
      issueStatus: issued.status,
      startStatus: started.status,
      body: started.body,
    };
  }

  async snapshotDb(): Promise<Uint8Array> {
    const raw = (
      this.db.raw as unknown as { serialize: () => Uint8Array }
    ).serialize();
    return raw;
  }

  restoreDb(bytes: Uint8Array): void {
    const file = path.join(
      os.tmpdir(),
      `lb-restore-${Date.now()}-${Math.random().toString(16).slice(2)}.sqlite`,
    );
    const copy = new Uint8Array(bytes.length);
    copy.set(bytes);
    fs.writeFileSync(file, copy);
    const raw = new DatabaseSync(file);
    const db = new SqliteD1(raw);
    (this as { db: SqliteD1 }).db = db;
    this.env.LEADERBOARD_DB = db;
  }
}

export async function createTestHarness(
  options: HarnessOptions = {},
): Promise<TestHarness> {
  return TestHarness.create(options);
}
