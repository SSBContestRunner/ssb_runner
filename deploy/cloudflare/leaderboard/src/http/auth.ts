// Bearer and Web cookie session authentication.

import { dbFirst, dbRun } from '../db/client.ts';
import type { PlayerRow } from '../domain/models.ts';
import { sha256Hex } from '../protocol/crypto.ts';
import { ProblemError } from './problem.ts';
import type { AppRuntime } from './runtime.ts';
import { enforceCsrf, readSessionCookie } from './security.ts';

export type CredentialType = 'bearer' | 'cookie';

export interface AuthResult {
  player: PlayerRow;
  credentialType: CredentialType;
}

const TOKEN_RE = /^[A-Za-z0-9_-]{40,128}$/;
const BEARER_RE = /^Bearer ([A-Za-z0-9_-]{40,128})$/;

export function extractBearerToken(request: Request): string | null {
  const header = request.headers.get('authorization');
  if (!header) return null;
  const match = BEARER_RE.exec(header.trim());
  if (!match) return null;
  const token = match[1] ?? '';
  return TOKEN_RE.test(token) ? token : null;
}

export interface CredentialCandidate {
  token: string;
  credentialType: CredentialType;
}

export function extractCredential(
  runtime: AppRuntime,
  request: Request,
): CredentialCandidate | null {
  const bearer = extractBearerToken(request);
  if (bearer) return { token: bearer, credentialType: 'bearer' };
  if (runtime.config.hostMode === 'web') {
    const cookie = readSessionCookie(request);
    if (cookie && TOKEN_RE.test(cookie)) {
      return { token: cookie, credentialType: 'cookie' };
    }
  }
  return null;
}

export async function verifyCredential(
  runtime: AppRuntime,
  request: Request,
): Promise<AuthResult | null> {
  const credential = extractCredential(runtime, request);
  if (!credential) return null;
  const tokenHash = await sha256Hex(credential.token);
  const player = await dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE token_hash = ?',
    tokenHash,
  );
  if (!player) return null;
  if (player.token_hash !== tokenHash) return null;
  const now = runtime.now;
  const absoluteExpiry = Math.min(
    player.token_expires_at,
    player.last_seen_at + runtime.config.tokenIdleDays * 86_400_000,
  );
  // Idle expiry is computed exactly; throttled last_seen writes never extend expiry.
  if (now >= absoluteExpiry) return null;
  if (player.token_expires_at <= now) return null;
  // Refresh last_seen_at at most once per hour on successful auth.
  if (now - player.last_seen_at > 3_600_000) {
    try {
      await dbRun(
        runtime.db,
        'UPDATE players SET last_seen_at = ? WHERE id = ? AND last_seen_at < ?',
        now,
        player.id,
        now - 3_600_000,
      );
    } catch {
      // Throttled bookkeeping failure must not turn a valid session into 401.
    }
  }
  return { player, credentialType: credential.credentialType };
}

export async function requireAuth(
  runtime: AppRuntime,
  request: Request,
): Promise<AuthResult> {
  const result = await verifyCredential(runtime, request);
  if (!result) {
    throw new ProblemError(401, 'unauthorized');
  }
  enforceCsrf(request, runtime.ctx, runtime.config, result.credentialType);
  return result;
}

export function assertPlayerNotPending(player: PlayerRow): void {
  if (player.status === 'pending_deletion') {
    throw new ProblemError(403, 'account_pending_deletion');
  }
}

export function assertPlayerActive(player: PlayerRow): void {
  if (player.status === 'pending_deletion') {
    throw new ProblemError(403, 'account_pending_deletion');
  }
  if (player.status === 'banned') {
    throw new ProblemError(403, 'account_banned');
  }
}

export async function reloadPlayer(
  runtime: AppRuntime,
  playerId: string,
): Promise<PlayerRow | null> {
  return dbFirst<PlayerRow>(
    runtime.db,
    'SELECT * FROM players WHERE id = ?',
    playerId,
  );
}
