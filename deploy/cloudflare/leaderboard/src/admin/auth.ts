// Cloudflare Access JWT verification (EdDSA / Ed25519 fixed public key).

import { ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { base64UrlDecode } from '../protocol/crypto.ts';
import { parseStrictJson } from '../util/strictJson.ts';

export interface AdminIdentity {
  sub: string;
  payload: Record<string, unknown>;
}

function decodeJwtPart(part: string): Record<string, unknown> | null {
  try {
    const bytes = base64UrlDecode(part);
    const parsed = parseStrictJson(new TextDecoder().decode(bytes));
    if (
      parsed === null ||
      typeof parsed !== 'object' ||
      Array.isArray(parsed)
    ) {
      return null;
    }
    return parsed as Record<string, unknown>;
  } catch {
    return null;
  }
}

export async function requireAdmin(
  runtime: AppRuntime,
  request: Request,
): Promise<AdminIdentity> {
  const config = runtime.config;
  if (
    config.admin.publicKey.length === 0 ||
    config.admin.iss.length === 0 ||
    config.admin.aud.length === 0
  ) {
    throw new ProblemError(503, 'service_unavailable');
  }
  const token = request.headers.get('cf-access-jwt-assertion');
  if (!token) throw new ProblemError(401, 'unauthorized');
  const parts = token.split('.');
  if (parts.length !== 3) throw new ProblemError(401, 'unauthorized');
  const [headerB64, payloadB64, signatureB64] = parts as [
    string,
    string,
    string,
  ];
  const header = decodeJwtPart(headerB64);
  const payload = decodeJwtPart(payloadB64);
  if (!header || !payload) throw new ProblemError(401, 'unauthorized');
  if (header.alg !== 'EdDSA') throw new ProblemError(401, 'unauthorized');
  if (typeof payload.sub !== 'string' || payload.sub.length === 0) {
    throw new ProblemError(401, 'unauthorized');
  }
  if (payload.iss !== config.admin.iss) {
    throw new ProblemError(401, 'unauthorized');
  }
  const aud = payload.aud;
  const audMatches =
    typeof aud === 'string'
      ? aud === config.admin.aud
      : Array.isArray(aud) && aud.some((v) => v === config.admin.aud);
  if (!audMatches) throw new ProblemError(401, 'unauthorized');
  const exp = payload.exp;
  if (typeof exp !== 'number' || !Number.isFinite(exp)) {
    throw new ProblemError(401, 'unauthorized');
  }
  if (exp * 1000 <= runtime.now) {
    throw new ProblemError(401, 'unauthorized');
  }
  let signature: Uint8Array;
  let publicKeyBytes: Uint8Array;
  try {
    signature = base64UrlDecode(signatureB64);
    publicKeyBytes = base64UrlDecode(config.admin.publicKey);
  } catch {
    throw new ProblemError(401, 'unauthorized');
  }
  if (signature.length !== 64 || publicKeyBytes.length !== 32) {
    throw new ProblemError(401, 'unauthorized');
  }
  let ok = false;
  try {
    const keyCopy = new Uint8Array(publicKeyBytes.length);
    keyCopy.set(publicKeyBytes);
    const key = await crypto.subtle.importKey(
      'raw',
      keyCopy,
      { name: 'Ed25519' },
      false,
      ['verify'],
    );
    const data = new TextEncoder().encode(`${headerB64}.${payloadB64}`);
    const sigCopy = new Uint8Array(signature.length);
    sigCopy.set(signature);
    ok = await crypto.subtle.verify({ name: 'Ed25519' }, key, sigCopy, data);
  } catch {
    ok = false;
  }
  if (!ok) throw new ProblemError(401, 'unauthorized');
  return { sub: payload.sub, payload };
}
