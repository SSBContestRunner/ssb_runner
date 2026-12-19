// Fail-closed configuration parsing from Worker env vars. Any missing or invalid
// critical config (trust, secrets, timings, enums) rejects the whole environment.

import {
  CLOCK_TOLERANCE_MS,
  CONSENT_VERSION,
  CONTENT_VERSION,
  CONTEST_ID,
  DIFFICULTY_ID,
  DURATION_SECONDS,
  GENERATOR_VERSION,
  MALFORMED_ATTEMPT_LIMIT,
  MODE_ID,
  PAYLOAD_MAX_BYTES,
  RAW_FIELD_MAX_CHARS,
  RULESET_VERSION,
  SEED_POOL_VERSION,
  START_GRACE_MS,
  SUBMIT_GRACE_MS,
} from './protocol/constants.ts';
import { parseTrustConfig, type TrustConfig } from './trust/trust.ts';
import { parseStrictJson, StrictJsonError } from './util/strictJson.ts';

export interface RateLimitRule {
  limit: number;
  windowSec: number;
}

export interface RiskThresholds {
  maxAnswersPerMinute: number;
  maxAccuracyTimesSpeed: number;
  maxSkipRate: number;
  minAnswerCoverage: number;
  maxBurstFraction: number;
  maxRecentAbandons: number;
  rapidCallsignChangeWindowMs: number;
}

export interface AppConfig {
  hostMode: 'web' | 'desktop';
  trust: TrustConfig;
  issueNewManifestVersions: number[];
  minManifestVersion: number;
  startGraceMs: number;
  submitGraceMs: number;
  clockToleranceMs: number;
  reservationTtlMs: number;
  tokenTtlDays: number;
  tokenIdleDays: number;
  detailsRetentionDays: number;
  auditWindowDays: number;
  consentVersion: string;
  malformedAttemptLimit: number;
  payloadMaxBytes: number;
  rawFieldMaxChars: number;
  allowedOrigins: string[];
  flags: {
    registration: boolean;
    issue: boolean;
    submit: boolean;
    publicLeaderboard: boolean;
    readonly: boolean;
  };
  turnstileRequired: boolean;
  powDifficultyBits: number;
  powTtlMs: number;
  dailyQuota: number;
  newAccountQuota: number;
  registerDailyBudget: number;
  budgetDau: number;
  availableReserveDivisor: number;
  budgetPartitionCaps: Record<string, number>;
  supplyDefaultDailyConsumption: number;
  rateLimits: Record<string, RateLimitRule>;
  risk: RiskThresholds;
  tombstoneKeyVersion: number;
  versions: {
    contestId: string;
    modeId: string;
    difficultyId: string;
    durationSeconds: number;
    rulesetVersion: number;
    contentVersion: string;
    generatorVersion: number;
    seedPoolVersion: number;
  };
  admin: {
    publicKey: string;
    iss: string;
    aud: string;
  };
  serverSecret: string;
}

export type ConfigResult =
  | { ok: true; config: AppConfig }
  | { ok: false; error: string };

type EnvRecord = Record<string, unknown>;

function readString(env: EnvRecord, key: string): string | undefined {
  const value = env[key];
  if (value === undefined || value === null) return undefined;
  return typeof value === 'string' ? value : String(value);
}

function parseIntStrict(
  raw: string | undefined,
  fallback: number,
  min: number,
  max: number,
): number | null {
  if (raw === undefined || raw === '') return fallback;
  if (!/^-?[0-9]+$/.test(raw)) return null;
  const value = Number(raw);
  if (!Number.isSafeInteger(value) || value < min || value > max) return null;
  return value;
}

function parseBool(raw: string | undefined, fallback: boolean): boolean | null {
  if (raw === undefined || raw === '') return fallback;
  if (raw === 'true') return true;
  if (raw === 'false') return false;
  return null;
}

function parseJsonObject(
  raw: string | undefined,
): Record<string, unknown> | null {
  if (raw === undefined || raw.trim() === '') return {};
  try {
    const parsed = parseStrictJson(raw);
    if (
      parsed === null ||
      typeof parsed !== 'object' ||
      Array.isArray(parsed)
    ) {
      return null;
    }
    return parsed as Record<string, unknown>;
  } catch (err) {
    return err instanceof StrictJsonError ? null : null;
  }
}

export const DEFAULT_RATE_LIMITS: Record<string, RateLimitRule> = {
  challenge: { limit: 60, windowSec: 60 },
  register: { limit: 20, windowSec: 60 },
  recover: { limit: 20, windowSec: 60 },
  recovery_code_rotate: { limit: 20, windowSec: 60 },
  rotate: { limit: 60, windowSec: 60 },
  ticket_issue: { limit: 30, windowSec: 60 },
  ticket_start: { limit: 120, windowSec: 60 },
  ticket_abandon: { limit: 30, windowSec: 60 },
  submit: { limit: 60, windowSec: 60 },
  result: { limit: 120, windowSec: 60 },
  mine: { limit: 60, windowSec: 60 },
  leaderboard: { limit: 300, windowSec: 60 },
  delete_cancel: { limit: 10, windowSec: 60 },
  callsign: { limit: 10, windowSec: 60 },
  claim: { limit: 10, windowSec: 60 },
  privacy: { limit: 20, windowSec: 60 },
  run_visibility: { limit: 30, windowSec: 60 },
  delete_request: { limit: 10, windowSec: 60 },
};

const DEFAULT_RISK: RiskThresholds = {
  maxAnswersPerMinute: 600,
  maxAccuracyTimesSpeed: 600,
  maxSkipRate: 1.0000001,
  minAnswerCoverage: 0,
  maxBurstFraction: 1.0000001,
  maxRecentAbandons: 100,
  rapidCallsignChangeWindowMs: 0,
};

export function parseConfig(env: EnvRecord): ConfigResult {
  const hostModeRaw = readString(env, 'HOST_MODE') ?? 'web';
  if (hostModeRaw !== 'web' && hostModeRaw !== 'desktop') {
    return { ok: false, error: 'HOST_MODE invalid' };
  }
  const hostMode = hostModeRaw;

  const serverSecret = readString(env, 'LB_SERVER_SECRET') ?? '';
  if (serverSecret.length < 16) {
    return { ok: false, error: 'LB_SERVER_SECRET missing or too short' };
  }

  const minManifestVersion = parseIntStrict(
    readString(env, 'MIN_MANIFEST_VERSION'),
    Number.NaN,
    1,
    1_000_000,
  );
  if (minManifestVersion === null || Number.isNaN(minManifestVersion)) {
    return { ok: false, error: 'MIN_MANIFEST_VERSION missing or invalid' };
  }
  const trustRaw = readString(env, 'MANIFEST_TRUST');
  if (trustRaw === undefined) {
    return { ok: false, error: 'MANIFEST_TRUST missing' };
  }
  const trustResult = parseTrustConfig(trustRaw, minManifestVersion);
  if (!trustResult.ok) return { ok: false, error: trustResult.error };
  const trust: TrustConfig = trustResult.config;

  const issueNewRaw = readString(env, 'ISSUE_NEW_MANIFEST_VERSIONS');
  const issueNewManifestVersions: number[] = [];
  if (issueNewRaw !== undefined && issueNewRaw !== '') {
    let parsed: unknown;
    try {
      parsed = parseStrictJson(issueNewRaw);
    } catch {
      return { ok: false, error: 'ISSUE_NEW_MANIFEST_VERSIONS invalid JSON' };
    }
    if (!Array.isArray(parsed)) {
      return { ok: false, error: 'ISSUE_NEW_MANIFEST_VERSIONS must be array' };
    }
    for (const item of parsed) {
      if (typeof item !== 'number' || !Number.isSafeInteger(item) || item < 1) {
        return {
          ok: false,
          error: 'ISSUE_NEW_MANIFEST_VERSIONS entry invalid',
        };
      }
      const entry = trust.versions.get(item);
      if (!entry || !entry.acceptExisting || entry.revoked) {
        return {
          ok: false,
          error: 'ISSUE_NEW_MANIFEST_VERSIONS references unknown version',
        };
      }
      if (item < minManifestVersion) {
        return { ok: false, error: 'issue_new version below minimum' };
      }
      if (!issueNewManifestVersions.includes(item)) {
        issueNewManifestVersions.push(item);
      }
    }
  } else {
    for (const entry of trust.versions.values()) {
      if (entry.issueNew && entry.acceptExisting && !entry.revoked) {
        issueNewManifestVersions.push(entry.manifestVersion);
      }
    }
  }
  if (issueNewManifestVersions.length === 0) {
    // Allowed: fail-closed for new issuance, but config itself stays valid so reads and
    // existing-ticket submissions still work.
  }

  const startGraceMs = parseIntStrict(
    readString(env, 'START_GRACE_MS'),
    START_GRACE_MS,
    0,
    86_400_000,
  );
  const submitGraceMs = parseIntStrict(
    readString(env, 'SUBMIT_GRACE_MS'),
    SUBMIT_GRACE_MS,
    0,
    86_400_000,
  );
  const clockToleranceMs = parseIntStrict(
    readString(env, 'CLOCK_TOLERANCE_MS'),
    CLOCK_TOLERANCE_MS,
    0,
    60_000,
  );
  if (
    startGraceMs === null ||
    submitGraceMs === null ||
    clockToleranceMs === null
  ) {
    return { ok: false, error: 'timing constants invalid' };
  }
  const reservationTtlMs = parseIntStrict(
    readString(env, 'RESERVATION_TTL_MS'),
    120_000,
    1_000,
    3_600_000,
  );
  const tokenTtlDays = parseIntStrict(
    readString(env, 'TOKEN_TTL_DAYS'),
    90,
    1,
    365,
  );
  const tokenIdleDays = parseIntStrict(
    readString(env, 'TOKEN_IDLE_DAYS'),
    30,
    1,
    365,
  );
  const detailsRetentionDays = parseIntStrict(
    readString(env, 'DETAILS_RETENTION_DAYS'),
    90,
    1,
    3650,
  );
  const auditWindowDays = parseIntStrict(
    readString(env, 'AUDIT_WINDOW_DAYS'),
    90,
    0,
    3650,
  );
  const malformedAttemptLimit = parseIntStrict(
    readString(env, 'MALFORMED_ATTEMPT_LIMIT'),
    MALFORMED_ATTEMPT_LIMIT,
    1,
    20,
  );
  const payloadMaxBytes = parseIntStrict(
    readString(env, 'PAYLOAD_MAX_BYTES'),
    PAYLOAD_MAX_BYTES,
    1024,
    1_048_576,
  );
  const rawFieldMaxChars = parseIntStrict(
    readString(env, 'RAW_FIELD_MAX_CHARS'),
    RAW_FIELD_MAX_CHARS,
    1,
    64,
  );
  if (
    reservationTtlMs === null ||
    tokenTtlDays === null ||
    tokenIdleDays === null ||
    detailsRetentionDays === null ||
    auditWindowDays === null ||
    malformedAttemptLimit === null ||
    payloadMaxBytes === null ||
    rawFieldMaxChars === null
  ) {
    return { ok: false, error: 'numeric config invalid' };
  }
  const consentVersion = readString(env, 'CONSENT_VERSION') ?? CONSENT_VERSION;
  if (consentVersion.trim() === '') {
    return { ok: false, error: 'CONSENT_VERSION invalid' };
  }

  const allowedOriginsRaw = readString(env, 'ALLOWED_ORIGINS') ?? '';
  const allowedOrigins = allowedOriginsRaw
    .split(',')
    .map((o) => o.trim())
    .filter((o) => o.length > 0);
  for (const origin of allowedOrigins) {
    if (!/^https?:\/\/[A-Za-z0-9.-]+(:\d+)?$/.test(origin)) {
      return { ok: false, error: 'ALLOWED_ORIGINS invalid entry' };
    }
    if (origin.includes('*')) {
      return { ok: false, error: 'ALLOWED_ORIGINS wildcard forbidden' };
    }
  }
  if (hostMode === 'desktop' && allowedOrigins.length > 0) {
    // Desktop entry host must not expose readable CORS to Web origins.
    return {
      ok: false,
      error: 'desktop host must not allow browser origins',
    };
  }

  const registration = parseBool(readString(env, 'ENABLE_REGISTRATION'), false);
  const issue = parseBool(readString(env, 'ENABLE_ISSUE'), false);
  const submit = parseBool(readString(env, 'ENABLE_SUBMIT'), false);
  const publicLeaderboard = parseBool(
    readString(env, 'ENABLE_PUBLIC_LEADERBOARD'),
    false,
  );
  const readonly = parseBool(readString(env, 'READONLY_MODE'), true);
  const turnstileRequired = parseBool(
    readString(env, 'TURNSTILE_REQUIRED'),
    false,
  );
  if (
    registration === null ||
    issue === null ||
    submit === null ||
    publicLeaderboard === null ||
    readonly === null ||
    turnstileRequired === null
  ) {
    return { ok: false, error: 'feature flag invalid' };
  }

  const powDifficultyBits = parseIntStrict(
    readString(env, 'POW_DIFFICULTY_BITS'),
    16,
    0,
    32,
  );
  const powTtlMs = parseIntStrict(
    readString(env, 'POW_TTL_MS'),
    300_000,
    1_000,
    3_600_000,
  );
  if (powDifficultyBits === null || powTtlMs === null) {
    return { ok: false, error: 'pow config invalid' };
  }

  const dailyQuota = parseIntStrict(readString(env, 'DAILY_QUOTA'), 3, 1, 100);
  const newAccountQuota = parseIntStrict(
    readString(env, 'NEW_ACCOUNT_QUOTA'),
    1,
    1,
    100,
  );
  const registerDailyBudget = parseIntStrict(
    readString(env, 'REGISTER_DAILY_BUDGET'),
    500,
    0,
    10_000_000,
  );
  const budgetDau = parseIntStrict(
    readString(env, 'BUDGET_DAU'),
    150,
    0,
    10_000_000,
  );
  const availableReserveDivisor = parseIntStrict(
    readString(env, 'AVAILABLE_RESERVE_DIVISOR'),
    60,
    1,
    100_000,
  );
  const supplyDefaultDailyConsumption = parseIntStrict(
    readString(env, 'SUPPLY_DEFAULT_DAILY_CONSUMPTION'),
    1,
    1,
    1_000_000,
  );
  const tombstoneKeyVersion = parseIntStrict(
    readString(env, 'TOMBSTONE_KEY_VERSION'),
    1,
    1,
    1000,
  );
  if (
    dailyQuota === null ||
    newAccountQuota === null ||
    registerDailyBudget === null ||
    budgetDau === null ||
    availableReserveDivisor === null ||
    supplyDefaultDailyConsumption === null ||
    tombstoneKeyVersion === null
  ) {
    return { ok: false, error: 'quota/budget config invalid' };
  }

  const partitionCapsRaw = parseJsonObject(
    readString(env, 'BUDGET_PARTITION_CAPS'),
  );
  if (partitionCapsRaw === null) {
    return { ok: false, error: 'BUDGET_PARTITION_CAPS invalid' };
  }
  const budgetPartitionCaps: Record<string, number> = {};
  for (const [key, value] of Object.entries(partitionCapsRaw)) {
    if (
      typeof value !== 'number' ||
      !Number.isSafeInteger(value) ||
      value < 0
    ) {
      return { ok: false, error: 'BUDGET_PARTITION_CAPS entry invalid' };
    }
    budgetPartitionCaps[key] = value;
  }

  const rateLimitsRaw = parseJsonObject(readString(env, 'RATE_LIMITS'));
  if (rateLimitsRaw === null) {
    return { ok: false, error: 'RATE_LIMITS invalid' };
  }
  const rateLimits: Record<string, RateLimitRule> = { ...DEFAULT_RATE_LIMITS };
  for (const [key, value] of Object.entries(rateLimitsRaw)) {
    if (value === null || typeof value !== 'object' || Array.isArray(value)) {
      return { ok: false, error: 'RATE_LIMITS entry invalid' };
    }
    const record = value as Record<string, unknown>;
    const limit = record.limit;
    const windowSec = record.windowSec;
    if (
      typeof limit !== 'number' ||
      !Number.isSafeInteger(limit) ||
      limit < 1 ||
      typeof windowSec !== 'number' ||
      !Number.isSafeInteger(windowSec) ||
      windowSec < 1
    ) {
      return { ok: false, error: 'RATE_LIMITS entry invalid' };
    }
    rateLimits[key] = { limit, windowSec };
  }

  const riskRaw = parseJsonObject(readString(env, 'RISK_CONFIG'));
  if (riskRaw === null) {
    return { ok: false, error: 'RISK_CONFIG invalid' };
  }
  const risk: RiskThresholds = { ...DEFAULT_RISK };
  for (const [key, value] of Object.entries(riskRaw)) {
    if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) {
      return { ok: false, error: `RISK_CONFIG ${key} invalid` };
    }
    if (key === 'maxAnswersPerMinute') risk.maxAnswersPerMinute = value;
    else if (key === 'maxAccuracyTimesSpeed')
      risk.maxAccuracyTimesSpeed = value;
    else if (key === 'maxSkipRate') risk.maxSkipRate = value;
    else if (key === 'minAnswerCoverage') risk.minAnswerCoverage = value;
    else if (key === 'maxBurstFraction') risk.maxBurstFraction = value;
    else if (key === 'maxRecentAbandons') risk.maxRecentAbandons = value;
    else if (key === 'rapidCallsignChangeWindowMs')
      risk.rapidCallsignChangeWindowMs = value;
    else return { ok: false, error: `RISK_CONFIG unknown field ${key}` };
  }

  const contestId = readString(env, 'CONTEST_ID') ?? CONTEST_ID;
  const modeId = readString(env, 'MODE_ID') ?? MODE_ID;
  const difficultyId = readString(env, 'DIFFICULTY_ID') ?? DIFFICULTY_ID;
  const durationSeconds = parseIntStrict(
    readString(env, 'DURATION_SECONDS'),
    DURATION_SECONDS,
    1,
    86_400,
  );
  const rulesetVersion = parseIntStrict(
    readString(env, 'RULESET_VERSION'),
    RULESET_VERSION,
    1,
    1_000_000,
  );
  const generatorVersion = parseIntStrict(
    readString(env, 'GENERATOR_VERSION'),
    GENERATOR_VERSION,
    1,
    1_000_000,
  );
  const seedPoolVersion = parseIntStrict(
    readString(env, 'SEED_POOL_VERSION'),
    SEED_POOL_VERSION,
    1,
    1_000_000,
  );
  const contentVersion = readString(env, 'CONTENT_VERSION') ?? CONTENT_VERSION;
  if (
    contestId !== CONTEST_ID ||
    modeId !== MODE_ID ||
    difficultyId !== DIFFICULTY_ID ||
    durationSeconds === null ||
    rulesetVersion === null ||
    generatorVersion === null ||
    seedPoolVersion === null ||
    contentVersion.trim() === ''
  ) {
    return { ok: false, error: 'board version constants invalid' };
  }

  const adminPublicKey = readString(env, 'ADMIN_ACCESS_PUBLIC_KEY') ?? '';
  const adminIss = readString(env, 'ADMIN_ACCESS_ISS') ?? '';
  const adminAud = readString(env, 'ADMIN_ACCESS_AUD') ?? '';
  if (adminPublicKey.length > 0) {
    try {
      const bytes = Uint8Array.from(
        atob(adminPublicKey.replace(/-/g, '+').replace(/_/g, '/')),
        (c) => c.charCodeAt(0),
      );
      if (bytes.length !== 32) {
        return { ok: false, error: 'ADMIN_ACCESS_PUBLIC_KEY length invalid' };
      }
    } catch {
      return { ok: false, error: 'ADMIN_ACCESS_PUBLIC_KEY invalid base64url' };
    }
  }

  return {
    ok: true,
    config: {
      hostMode,
      trust,
      issueNewManifestVersions,
      minManifestVersion,
      startGraceMs,
      submitGraceMs,
      clockToleranceMs,
      reservationTtlMs,
      tokenTtlDays,
      tokenIdleDays,
      detailsRetentionDays,
      auditWindowDays,
      consentVersion,
      malformedAttemptLimit,
      payloadMaxBytes,
      rawFieldMaxChars,
      allowedOrigins,
      flags: {
        registration,
        issue,
        submit,
        publicLeaderboard,
        readonly,
      },
      turnstileRequired,
      powDifficultyBits,
      powTtlMs,
      dailyQuota,
      newAccountQuota,
      registerDailyBudget,
      budgetDau,
      availableReserveDivisor,
      budgetPartitionCaps,
      supplyDefaultDailyConsumption,
      rateLimits,
      risk,
      tombstoneKeyVersion,
      versions: {
        contestId,
        modeId,
        difficultyId,
        durationSeconds,
        rulesetVersion,
        contentVersion,
        generatorVersion,
        seedPoolVersion,
      },
      admin: {
        publicKey: adminPublicKey,
        iss: adminIss,
        aud: adminAud,
      },
      serverSecret,
    },
  };
}

export function issueNewSet(config: AppConfig): ReadonlySet<number> {
  return new Set(config.issueNewManifestVersions);
}
