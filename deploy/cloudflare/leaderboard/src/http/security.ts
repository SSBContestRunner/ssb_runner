// Security headers, CORS exact-origin whitelist, cookies and CSRF helpers.

import type { AppConfig } from '../config.ts';
import type { RequestContext } from './context.ts';
import { ProblemError } from './problem.ts';

export const SESSION_COOKIE = '__Host-lb_session';
export const CSRF_COOKIE = 'lb_csrf';
export const CSRF_HEADER = 'x-csrf-token';

export function isAllowedOrigin(config: AppConfig, origin: string): boolean {
  return config.allowedOrigins.includes(origin);
}

export function corsHeadersFor(
  config: AppConfig,
  origin: string | null,
): Record<string, string> {
  if (origin === null) return {};
  if (!isAllowedOrigin(config, origin)) return {};
  const headers: Record<string, string> = {
    'access-control-allow-origin': origin,
    vary: 'Origin',
  };
  if (config.hostMode === 'web') {
    headers['access-control-allow-credentials'] = 'true';
  }
  return headers;
}

export function preflightResponse(
  config: AppConfig,
  origin: string | null,
): Response {
  const base: Record<string, string> = {
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
    'referrer-policy': 'no-referrer',
  };
  if (origin === null || !isAllowedOrigin(config, origin)) {
    return new Response(null, { status: 403, headers: base });
  }
  return new Response(null, {
    status: 204,
    headers: {
      ...base,
      ...corsHeadersFor(config, origin),
      'access-control-allow-methods': 'GET,POST,DELETE,OPTIONS',
      'access-control-allow-headers': `authorization,content-type,${CSRF_HEADER}`,
      'access-control-max-age': '600',
    },
  });
}

function parseCookieHeader(header: string | null): Map<string, string> {
  const map = new Map<string, string>();
  if (!header) return map;
  for (const part of header.split(';')) {
    const index = part.indexOf('=');
    if (index < 0) continue;
    const name = part.slice(0, index).trim();
    const value = part.slice(index + 1).trim();
    if (name.length > 0) map.set(name, value);
  }
  return map;
}

export function readSessionCookie(request: Request): string | null {
  return (
    parseCookieHeader(request.headers.get('cookie')).get(SESSION_COOKIE) ?? null
  );
}

export function readCsrfCookie(request: Request): string | null {
  return (
    parseCookieHeader(request.headers.get('cookie')).get(CSRF_COOKIE) ?? null
  );
}

export function buildSessionCookie(
  token: string,
  maxAgeSeconds: number,
): string {
  const maxAge = Math.max(0, Math.floor(maxAgeSeconds));
  return `${SESSION_COOKIE}=${token}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=${maxAge}`;
}

export function buildExpiredSessionCookie(): string {
  return `${SESSION_COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0`;
}

export function buildCsrfCookie(value: string, maxAgeSeconds: number): string {
  const maxAge = Math.max(0, Math.floor(maxAgeSeconds));
  return `${CSRF_COOKIE}=${value}; Path=/; Secure; SameSite=Strict; Max-Age=${maxAge}`;
}

export function buildExpiredCsrfCookie(): string {
  return `${CSRF_COOKIE}=; Path=/; Secure; SameSite=Strict; Max-Age=0`;
}

export function appendCookies(response: Response, cookies: string[]): Response {
  for (const cookie of cookies) {
    response.headers.append('set-cookie', cookie);
  }
  return response;
}

const WRITE_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);

export function isWriteMethod(method: string): boolean {
  return WRITE_METHODS.has(method.toUpperCase());
}

/**
 * Enforces Origin allow-list rules on writes and double-submit CSRF for cookie-auth
 * requests. In Web host mode all writes require an exact allowed Origin. In desktop
 * host mode a present Origin must not be a browser origin (allowedOrigins is empty).
 */
export function enforceCsrf(
  request: Request,
  ctx: RequestContext,
  config: AppConfig,
  credentialType: 'bearer' | 'cookie' | null,
): void {
  if (!isWriteMethod(request.method)) return;
  const origin = request.headers.get('origin');
  if (config.hostMode === 'web') {
    if (!origin || !isAllowedOrigin(config, origin)) {
      throw new ProblemError(403, 'invalid_origin');
    }
  } else {
    if (origin !== null && !isAllowedOrigin(config, origin)) {
      throw new ProblemError(403, 'invalid_origin');
    }
  }
  if (credentialType === 'cookie') {
    const cookieValue = readCsrfCookie(request);
    const headerValue = request.headers.get(CSRF_HEADER);
    if (
      !cookieValue ||
      cookieValue.length < 16 ||
      !headerValue ||
      headerValue !== cookieValue
    ) {
      throw new ProblemError(403, 'csrf_failed');
    }
  }
  void ctx;
}

export function hasValidCsrf(request: Request, config: AppConfig): boolean {
  if (config.hostMode === 'web') {
    const origin = request.headers.get('origin');
    if (!origin || !isAllowedOrigin(config, origin)) return false;
  } else {
    const origin = request.headers.get('origin');
    if (origin !== null && !isAllowedOrigin(config, origin)) return false;
  }
  const cookieValue = readCsrfCookie(request);
  const headerValue = request.headers.get(CSRF_HEADER);
  return Boolean(
    cookieValue &&
      cookieValue.length >= 16 &&
      headerValue &&
      headerValue === cookieValue,
  );
}
