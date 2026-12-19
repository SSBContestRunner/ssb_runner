// Anonymous identity, sessions, consent and /me (stages 5 + 6 R12).

import {
  changesOf,
  dbBatch,
  dbFirst,
  dbRun,
  isUniqueConstraintError,
  stmt,
} from '../db/client.ts';
import { resolveContinent } from '../domain/continent.ts';
import { loadEffectiveFlags } from '../domain/flags.ts';
import type { PlayerRow } from '../domain/models.ts';
import {
  appendSecurityEvent,
  runWithSecurityLog,
} from '../domain/securityLog.ts';
import {
  assertPlayerNotPending,
  type CredentialType,
  requireAuth,
} from '../http/auth.ts';
import { assertExactKeys, readJsonObject } from '../http/body.ts';
import { jsonResponse, ProblemError } from '../http/problem.ts';
import { checkRateLimit } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import {
  appendCookies,
  buildCsrfCookie,
  buildExpiredCsrfCookie,
  buildExpiredSessionCookie,
  buildSessionCookie,
  readCsrfCookie,
} from '../http/security.ts';
import { validateCallsignBinding } from '../lifecycle/callsign.ts';
import { verifyRecoveryCodeOrThrow } from '../lifecycle/recovery.ts';
import { dayKey, nextUtcMidnight } from '../protocol/board.ts';
import { normalizeCallsign } from '../protocol/callsign.ts';
import {
  generateRecoveryCode,
  generateToken,
  randomHex,
  randomId,
  sha256Hex,
} from '../protocol/crypto.ts';
import {
  getCurrentTicketView,
  getQuotaSummary,
  lazyExpirePlayerTickets,
} from '../tickets/quota.ts';
import { createPoWChallenge, verifyPoW } from './pow.ts';

const TOKEN_TTL_MS_PER_DAY = 86_400_000;

function tokenExpiry(config: { tokenTtlDays: number }, now: number): number {
  return now + config.tokenTtlDays * TOKEN_TTL_MS_PER_DAY;
}

function csrfValueFor(request: Request): string {
  const existing = readCsrfCookie(request);
  if (existing && existing.length >= 16) return existing;
  return randomHex(32);
}

function appendSessionCookies(
  response: Response,
  request: Request,
  runtime: AppRuntime,
  token: string,
  expiresAt: number,
): Response {
  const maxAge = Math.max(0, Math.floor((expiresAt - runtime.now) / 1000));
  return appendCookies(response, [
    buildSessionCookie(token, maxAge),
    buildCsrfCookie(csrfValueFor(request), maxAge),
  ]);
}

function appendExpiredCookies(response: Response): Response {
  return appendCookies(response, [
    buildExpiredSessionCookie(),
    buildExpiredCsrfCookie(),
  ]);
}

async function defaultTurnstileVerify(
  runtime: AppRuntime,
  token: string,
  ip: string,
): Promise<boolean> {
  const secret = runtime.envex.TURNSTILE_SECRET;
  if (typeof secret !== 'string' || secret.length === 0) return false;
  try {
    const body = new URLSearchParams();
    body.set('secret', secret);
    body.set('response', token);
    if (ip) body.set('remoteip', ip);
    const res = await fetch(
      'https://challenges.cloudflare.com/turnstile/v0/siteverify',
      { method: 'POST', body },
    );
    if (!res.ok) return false;
    const data = (await res.json()) as { success?: boolean };
    return data.success === true;
  } catch {
    return false;
  }
}

export async function handleChallenge(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const flags = await loadEffectiveFlags(runtime.db, runtime.config);
  if (flags.readonly) throw new ProblemError(503, 'service_frozen');
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'challenge',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'asn', value: runtime.ctx.asn },
    ],
    runtime.now,
  );
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    allowEmpty: true,
  });
  assertExactKeys(body, ['purpose'], []);
  let purpose: 'standard' | 'claim' = 'standard';
  if (body.purpose !== undefined) {
    if (body.purpose !== 'standard' && body.purpose !== 'claim') {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'purpose invalid',
      });
    }
    purpose = body.purpose;
  }
  const challenge = await createPoWChallenge(
    runtime.config,
    runtime.now,
    purpose,
    { ip: runtime.ctx.ip, asn: runtime.ctx.asn },
  );
  return jsonResponse(challenge, 200);
}

export async function handleRegister(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const config = runtime.config;
  const flags = await loadEffectiveFlags(runtime.db, config);
  if (flags.readonly) throw new ProblemError(503, 'service_frozen');
  if (!flags.registration) throw new ProblemError(503, 'service_frozen');

  await checkRateLimit(
    runtime.db,
    config,
    'register',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'asn', value: runtime.ctx.asn },
    ],
    runtime.now,
  );

  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
    maxStringChars: 2048,
  });
  assertExactKeys(
    body,
    ['callsign', 'challenge', 'powNonce', 'purpose', 'turnstileToken'],
    ['callsign', 'challenge', 'powNonce'],
  );
  const purposeRaw = body.purpose ?? 'standard';
  if (purposeRaw !== 'standard' && purposeRaw !== 'claim') {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'purpose invalid',
    });
  }
  const purpose = purposeRaw;

  if (config.turnstileRequired && config.hostMode === 'web') {
    const turnstileToken = body.turnstileToken;
    if (typeof turnstileToken !== 'string' || turnstileToken.length === 0) {
      throw new ProblemError(400, 'turnstile_failed');
    }
    const ok = runtime.deps.turnstile
      ? await runtime.deps.turnstile.verify(turnstileToken, runtime.ctx.ip)
      : await defaultTurnstileVerify(runtime, turnstileToken, runtime.ctx.ip);
    if (!ok) throw new ProblemError(400, 'turnstile_failed');
  }

  const pow = await verifyPoW(
    config,
    runtime.now,
    purpose,
    { ip: runtime.ctx.ip, asn: runtime.ctx.asn },
    body.challenge,
    body.powNonce,
  );
  if (!pow.ok) {
    throw new ProblemError(400, pow.code);
  }

  let callsignNormalized: string | null = null;
  let continent: string | null = null;
  let tombstoneHmac: string | null = null;
  if (purpose === 'standard') {
    const check = await validateCallsignBinding(
      runtime.db,
      config,
      runtime.now,
      body.callsign,
    );
    if (!check.ok) {
      if (check.reason === 'tombstoned' || check.reason === 'taken') {
        throw new ProblemError(409, 'callsign_taken');
      }
      throw new ProblemError(400, 'invalid_callsign');
    }
    callsignNormalized = check.normalized;
    continent = check.continent;
    tombstoneHmac = check.tombstoneHmac;
  } else {
    const normalized = normalizeCallsign(body.callsign);
    if (!normalized.ok) {
      throw new ProblemError(400, 'invalid_callsign');
    }
    // Claim-only accounts stay unbound: the callsign is only submitted with a claim.
    callsignNormalized = null;
    continent = null;
  }

  const playerId = randomId('pl_');
  const publicId = randomId('pb_');
  const token = generateToken();
  const recoveryCode = generateRecoveryCode();
  const tokenHash = await sha256Hex(token);
  const recoveryHash = await sha256Hex(recoveryCode);
  const tokenExpiresAt = tokenExpiry(config, runtime.now);
  const claimOnly = purpose === 'claim' ? 1 : 0;
  const today = dayKey(runtime.now);

  const budgetUpsert = stmt(
    `INSERT INTO daily_budget_counters (utc_day, scope, partition, count, updated_at)
     VALUES (?, 'register', 'global', 1, ?)
     ON CONFLICT(utc_day, scope, partition)
     DO UPDATE SET count = daily_budget_counters.count + 1, updated_at = excluded.updated_at`,
    today,
    runtime.now,
  );
  const highWaterUpsert = stmt(
    `INSERT INTO daily_budget_high_water (utc_day, scope, partition, count, updated_at)
     SELECT utc_day, scope, partition, count, ?
     FROM daily_budget_counters
     WHERE utc_day = ? AND scope = 'register' AND partition = 'global'
     ON CONFLICT(utc_day, scope, partition)
     DO UPDATE SET count = MAX(daily_budget_high_water.count, excluded.count), updated_at = excluded.updated_at`,
    runtime.now,
    today,
  );
  const insertPlayer = stmt(
    `INSERT INTO players (
       id, public_id, hide_callsign, claim_only, display_name, name_norm,
       binding_version, station_callsign, station_continent, callsign_verified,
       callsign_changed_at, token_hash, token_expires_at, token_version,
       last_seen_at, recovery_hash, recovery_salt, consent_version, consented_at,
       created_at, status, delete_requested_at, purge_after, security_version
     )
     SELECT ?, ?, 0, ?, ?, ?, 1, ?, ?, 0, ?, ?, ?, 1, ?, ?, NULL, NULL, NULL, ?, 'active', NULL, NULL, 0
     WHERE (SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'register' AND partition = 'global') <= ?
       AND (? = 1 OR NOT EXISTS (SELECT 1 FROM players WHERE name_norm = ?))
       AND (? = 1 OR NOT EXISTS (SELECT 1 FROM deleted_callsigns WHERE name_hmac = ? AND purge_after > ?))`,
    playerId,
    publicId,
    claimOnly,
    callsignNormalized,
    callsignNormalized,
    callsignNormalized,
    continent,
    claimOnly === 1 ? null : runtime.now,
    tokenHash,
    tokenExpiresAt,
    runtime.now,
    recoveryHash,
    runtime.now,
    today,
    config.registerDailyBudget,
    claimOnly,
    callsignNormalized,
    claimOnly,
    tombstoneHmac,
    runtime.now,
  );

  let insertChanges = 0;
  try {
    const results = await dbBatch(runtime.db, [
      budgetUpsert,
      highWaterUpsert,
      insertPlayer,
    ]);
    insertChanges = changesOf(results[2]);
  } catch (err) {
    if (isUniqueConstraintError(err)) {
      throw new ProblemError(409, 'callsign_taken');
    }
    const budget = await dbFirst<{ count: number }>(
      runtime.db,
      `SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'register' AND partition = 'global'`,
      today,
    );
    if ((budget?.count ?? 0) > config.registerDailyBudget) {
      throw new ProblemError(429, 'budget_exhausted', {
        retryAfter: Math.max(
          1,
          Math.ceil((nextUtcMidnight(runtime.now) - runtime.now) / 1000),
        ),
      });
    }
    throw new ProblemError(409, 'callsign_taken');
  }
  if (insertChanges !== 1) {
    const budget = await dbFirst<{ count: number }>(
      runtime.db,
      `SELECT count FROM daily_budget_counters WHERE utc_day = ? AND scope = 'register' AND partition = 'global'`,
      today,
    );
    if ((budget?.count ?? 0) > config.registerDailyBudget) {
      throw new ProblemError(429, 'budget_exhausted', {
        retryAfter: Math.max(
          1,
          Math.ceil((nextUtcMidnight(runtime.now) - runtime.now) / 1000),
        ),
      });
    }
    throw new ProblemError(409, 'callsign_taken');
  }

  const responseBody: Record<string, unknown> = {
    playerId,
    publicId,
    recoveryCode,
  };
  let response = jsonResponse(responseBody, 201);
  if (config.hostMode === 'web') {
    response = appendSessionCookies(
      response,
      request,
      runtime,
      token,
      tokenExpiresAt,
    );
  } else {
    responseBody.token = token;
    response = jsonResponse(responseBody, 201);
  }
  return response;
}

export async function meResponseBody(
  runtime: AppRuntime,
  player: PlayerRow,
): Promise<Record<string, unknown>> {
  const config = runtime.config;
  await lazyExpirePlayerTickets(runtime.db, player.id, runtime.now, config);
  const quota = await getQuotaSummary(runtime.db, player, config, runtime.now);
  const currentTicket = await getCurrentTicketView(
    runtime.db,
    player.id,
    config,
    runtime.now,
  );
  return {
    publicId: player.public_id,
    displayName: player.display_name,
    stationCallsign: player.station_callsign,
    stationContinent: player.station_continent,
    callsignVerified: player.callsign_verified === 1,
    hideCallsign: player.hide_callsign === 1,
    consentVersion: player.consent_version,
    consentedAt: player.consented_at,
    tokenExpiresAt: player.token_expires_at,
    quota,
    currentTicket,
  };
}

export async function handleMe(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  return jsonResponse(await meResponseBody(runtime, player));
}

export async function handleConsent(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
  });
  assertExactKeys(body, ['consentVersion']);
  if (body.consentVersion !== runtime.config.consentVersion) {
    throw new ProblemError(400, 'unsupported_consent_version');
  }
  if (player.consent_version !== null) {
    if (player.consent_version !== runtime.config.consentVersion) {
      throw new ProblemError(400, 'unsupported_consent_version');
    }
    return jsonResponse({
      consentVersion: player.consent_version,
      consentedAt: player.consented_at,
    });
  }
  await dbRun(
    runtime.db,
    `UPDATE players SET consent_version = ?, consented_at = ?
     WHERE id = ? AND consent_version IS NULL`,
    runtime.config.consentVersion,
    runtime.now,
    player.id,
  );
  const refreshed = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    player.id,
  );
  if (!refreshed || refreshed.consent_version === null) {
    throw new ProblemError(503, 'not_committed');
  }
  return jsonResponse({
    consentVersion: refreshed.consent_version,
    consentedAt: refreshed.consented_at,
  });
}

export async function handleTokenRotate(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player, credentialType } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    allowEmpty: true,
  });
  const newToken = generateToken();
  const newHash = await sha256Hex(newToken);
  const newExpires = tokenExpiry(runtime.config, runtime.now);
  const result = await runWithSecurityLog(
    runtime,
    {
      type: 'token_rotate',
      playerId: player.id,
      version: player.token_version + 1,
      state: 'rotated',
    },
    async () => {
      const res = await dbRun(
        runtime.db,
        `UPDATE players
         SET token_hash = ?, token_expires_at = ?, token_version = token_version + 1, last_seen_at = ?
         WHERE id = ? AND token_hash = ? AND token_version = ?`,
        newHash,
        newExpires,
        runtime.now,
        player.id,
        player.token_hash,
        player.token_version,
      );
      if (changesOf(res) !== 1) {
        throw new ProblemError(401, 'unauthorized');
      }
      return { token: newToken, expiresAt: newExpires };
    },
    { credential: true },
  );
  return sessionDeliveryResponse(
    runtime,
    request,
    credentialType,
    { tokenExpiresAt: result.expiresAt },
    result.token,
    result.expiresAt,
  );
}

function sessionDeliveryResponse(
  runtime: AppRuntime,
  request: Request,
  credentialType: CredentialType,
  body: Record<string, unknown>,
  token: string,
  expiresAt: number,
): Response {
  if (credentialType === 'cookie') {
    const response = jsonResponse(body, 200);
    return appendSessionCookies(response, request, runtime, token, expiresAt);
  }
  return jsonResponse({ ...body, token }, 200);
}

export async function handleTokenRevoke(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player, credentialType } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    allowEmpty: true,
  });
  const randomHash = await sha256Hex(`revoked:${randomHex(64)}`);
  await runWithSecurityLog(
    runtime,
    {
      type: 'token_revoke',
      playerId: player.id,
      version: player.token_version + 1,
      state: 'revoked',
    },
    async () => {
      const res = await dbRun(
        runtime.db,
        `UPDATE players
         SET token_hash = ?, token_expires_at = 0, token_version = token_version + 1
         WHERE id = ? AND token_hash = ? AND token_version = ?`,
        randomHash,
        player.id,
        player.token_hash,
        player.token_version,
      );
      if (changesOf(res) !== 1) {
        throw new ProblemError(401, 'unauthorized');
      }
      return true;
    },
    { credential: true },
  );
  let response = jsonResponse({ revoked: true }, 200);
  if (runtime.config.hostMode === 'web' || credentialType === 'cookie') {
    response = appendExpiredCookies(response);
  }
  return response;
}

export async function handleTokenRecover(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const config = runtime.config;
  const flags = await loadEffectiveFlags(runtime.db, config);
  if (flags.readonly) {
    // Credential recovery is a write path; still useful during incidents. Allow it
    // unless explicitly frozen? Fail-safe: only block registration/issue/submit.
  }
  const body = await readJsonObject(request, {
    maxBytes: config.payloadMaxBytes,
    maxStringChars: 1024,
  });
  assertExactKeys(body, ['playerId', 'recoveryCode']);
  await checkRateLimit(
    runtime.db,
    config,
    'recover',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      {
        kind: 'player',
        value:
          typeof body.playerId === 'string' ? body.playerId.slice(0, 64) : '',
      },
    ],
    runtime.now,
  );
  if (
    typeof body.playerId !== 'string' ||
    typeof body.recoveryCode !== 'string'
  ) {
    throw new ProblemError(403, 'invalid_credentials');
  }
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    body.playerId,
  );
  if (
    !player ||
    player.status === 'pending_deletion' ||
    player.status === 'banned'
  ) {
    throw new ProblemError(403, 'invalid_credentials');
  }
  try {
    await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode, {
      uniformCode: 'invalid_credentials',
    });
  } catch (err) {
    if (err instanceof ProblemError) {
      throw new ProblemError(403, 'invalid_credentials');
    }
    throw err;
  }
  const newRecovery = generateRecoveryCode();
  const newRecoveryHash = await sha256Hex(newRecovery);
  const newToken = generateToken();
  const newTokenHash = await sha256Hex(newToken);
  const newExpires = tokenExpiry(config, runtime.now);
  const result = await runWithSecurityLog(
    runtime,
    {
      type: 'recover',
      playerId: player.id,
      version: player.token_version + 1,
      state: 'recovered',
    },
    async () => {
      const res = await dbRun(
        runtime.db,
        `UPDATE players
         SET recovery_hash = ?, token_hash = ?, token_expires_at = ?,
             token_version = token_version + 1, last_seen_at = ?
         WHERE id = ? AND recovery_hash = ?`,
        newRecoveryHash,
        newTokenHash,
        newExpires,
        runtime.now,
        player.id,
        player.recovery_hash,
      );
      if (changesOf(res) !== 1) {
        throw new ProblemError(403, 'invalid_credentials');
      }
      return true;
    },
    { credential: true },
  );
  void result;
  const responseBody: Record<string, unknown> = {
    playerId: player.id,
    publicId: player.public_id,
    recoveryCode: newRecovery,
  };
  let response = jsonResponse(responseBody, 200);
  if (config.hostMode === 'web') {
    response = appendSessionCookies(
      response,
      request,
      runtime,
      newToken,
      newExpires,
    );
  } else {
    responseBody.token = newToken;
    response = jsonResponse(responseBody, 200);
  }
  return response;
}

export async function handleRecoveryCodeRotate(
  runtime: AppRuntime,
  request: Request,
): Promise<Response> {
  const { player, credentialType } = await requireAuth(runtime, request);
  assertPlayerNotPending(player);
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
  const body = await readJsonObject(request, {
    maxBytes: runtime.config.payloadMaxBytes,
    maxStringChars: 1024,
  });
  assertExactKeys(body, ['recoveryCode']);
  await checkRateLimit(
    runtime.db,
    runtime.config,
    'recovery_code_rotate',
    [
      { kind: 'ip', value: runtime.ctx.ip },
      { kind: 'player', value: player.id },
    ],
    runtime.now,
  );
  await verifyRecoveryCodeOrThrow(runtime, player, body.recoveryCode);
  const newRecovery = generateRecoveryCode();
  const newRecoveryHash = await sha256Hex(newRecovery);
  const newToken = generateToken();
  const newTokenHash = await sha256Hex(newToken);
  const newExpires = tokenExpiry(runtime.config, runtime.now);
  await runWithSecurityLog(
    runtime,
    {
      type: 'recovery_code_rotate',
      playerId: player.id,
      version: player.token_version + 1,
      state: 'rotated',
    },
    async () => {
      const res = await dbRun(
        runtime.db,
        `UPDATE players
         SET recovery_hash = ?, token_hash = ?, token_expires_at = ?,
             token_version = token_version + 1, last_seen_at = ?
         WHERE id = ? AND recovery_hash = ?`,
        newRecoveryHash,
        newTokenHash,
        newExpires,
        runtime.now,
        player.id,
        player.recovery_hash,
      );
      if (changesOf(res) !== 1) {
        throw new ProblemError(403, 'recovery_code_invalid');
      }
      return true;
    },
    { credential: true },
  );
  const bodyOut: Record<string, unknown> = {
    recoveryCode: newRecovery,
    tokenExpiresAt: newExpires,
  };
  return sessionDeliveryResponse(
    runtime,
    request,
    credentialType,
    bodyOut,
    newToken,
    newExpires,
  );
}
