export interface CrashProxyEnv {
  GITHUB_TOKEN?: string;
  GITHUB_REPO: string;
  ALLOWED_ORIGINS: string;
  ISSUE_LABELS?: string;
  INCLUDE_VERSION_LABEL?: string;
  TURNSTILE_SECRET?: string;
  TURNSTILE_REQUIRED?: string;
  TURNSTILE_ACTION?: string;
  TURNSTILE_HOSTNAMES?: string;
  CRASH_LIMIT_BURST?: RateLimit;
  CRASH_LIMIT_MINUTE?: RateLimit;
  CRASH_DEDUP_KV?: KVNamespace;
}

export interface SanitizedCrashReport {
  version: string;
  build: string;
  platform: string;
  language: string;
  caughtAt: string;
  errorType: string;
  message: string;
  stack: string;
  log: string;
  fingerprint: string;
  description: string;
  contact: string;
}

const MAX_BODY_BYTES = 256 * 1024;
const MAX_MESSAGE_CHARS = 4 * 1024;
const MAX_STACK_CHARS = 32 * 1024;
const MAX_LOG_CHARS = 64 * 1024;
const MAX_DESCRIPTION_CHARS = 4 * 1024;
const MAX_CONTACT_CHARS = 256;
const MAX_TITLE_CHARS = 240;
const DEDUP_TTL_SECONDS = 24 * 60 * 60;
const GITHUB_API_VERSION = '2022-11-28';
const GITHUB_TIMEOUT_MS = 10_000;
const TURNSTILE_SITEVERIFY_URL =
  'https://challenges.cloudflare.com/turnstile/v0/siteverify';
const TURNSTILE_TIMEOUT_MS = 10_000;
const MAX_TURNSTILE_TOKEN_CHARS = 2048;
const DEFAULT_TURNSTILE_ACTION = 'crash_report';

const SECURITY_HEADERS: Record<string, string> = {
  'cache-control': 'no-store',
  'x-content-type-options': 'nosniff',
  'referrer-policy': 'no-referrer',
};

function jsonResponse(
  body: Record<string, unknown>,
  status: number,
  extraHeaders?: Record<string, string>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      ...SECURITY_HEADERS,
      ...extraHeaders,
    },
  });
}

function logEvent(fields: Record<string, unknown>): void {
  console.log(
    JSON.stringify({
      event: 'crash_proxy',
      ...fields,
    }),
  );
}

function normalizeOrigin(raw: string): string {
  const trimmed = raw.trim();
  let end = trimmed.length;
  while (end > 0 && trimmed.charCodeAt(end - 1) === 47 /* '/' */) {
    end--;
  }
  return end === trimmed.length ? trimmed : trimmed.slice(0, end);
}

function parseAllowedOrigins(raw: string | undefined): Set<string> {
  const result = new Set<string>();
  if (!raw) return result;
  for (const part of raw.split(',')) {
    const trimmed = normalizeOrigin(part);
    if (trimmed) result.add(trimmed);
  }
  return result;
}

function parseAllowedHostnames(raw: string | undefined): Set<string> {
  const result = new Set<string>();
  if (!raw) return result;
  for (const part of raw.split(',')) {
    const trimmed = part.trim().toLowerCase();
    if (trimmed) result.add(trimmed);
  }
  return result;
}

function getClientIp(request: Request): string | null {
  const ip =
    request.headers.get('cf-connecting-ip')?.trim() ||
    request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ||
    '';
  return ip || null;
}

function extractTurnstileToken(
  request: Request,
  parsedBody: unknown,
): string | null {
  const headerToken = request.headers.get('x-turnstile-token')?.trim();
  if (headerToken) {
    return headerToken;
  }
  if (
    typeof parsedBody === 'object' &&
    parsedBody !== null &&
    !Array.isArray(parsedBody)
  ) {
    const bodyToken = (parsedBody as Record<string, unknown>)[
      'cf-turnstile-response'
    ];
    if (typeof bodyToken === 'string' && bodyToken.trim()) {
      return bodyToken.trim();
    }
  }
  return null;
}

interface TurnstileVerifyResponse {
  success?: unknown;
  action?: unknown;
  hostname?: unknown;
  'error-codes'?: unknown;
}

async function verifyTurnstileToken(
  token: string,
  remoteIp: string | null,
  env: CrashProxyEnv,
  fetchImpl: typeof fetch,
): Promise<
  | { ok: true }
  | { ok: false; status: 403 | 503; outcome: string; errorCodes?: string[] }
> {
  const secret = env.TURNSTILE_SECRET?.trim() ?? '';
  const expectedAction =
    env.TURNSTILE_ACTION?.trim() || DEFAULT_TURNSTILE_ACTION;
  const expectedHostnames = parseAllowedHostnames(env.TURNSTILE_HOSTNAMES);

  if (!secret || expectedHostnames.size === 0) {
    return {
      ok: false,
      status: 503,
      outcome: 'turnstile_misconfigured',
    };
  }

  if (token.length === 0 || token.length > MAX_TURNSTILE_TOKEN_CHARS) {
    return {
      ok: false,
      status: 403,
      outcome: 'turnstile_invalid_token',
    };
  }

  const form = new URLSearchParams({
    secret,
    response: token,
  });
  if (remoteIp) {
    form.set('remoteip', remoteIp);
  }

  let verifyResult: TurnstileVerifyResponse;
  try {
    const response = await fetchImpl(TURNSTILE_SITEVERIFY_URL, {
      method: 'POST',
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: form,
      signal: AbortSignal.timeout(TURNSTILE_TIMEOUT_MS),
    });
    if (!response.ok) {
      return {
        ok: false,
        status: 403,
        outcome: 'turnstile_upstream_error',
      };
    }
    const parsed = (await response.json()) as unknown;
    if (
      typeof parsed !== 'object' ||
      parsed === null ||
      Array.isArray(parsed)
    ) {
      return {
        ok: false,
        status: 403,
        outcome: 'turnstile_invalid_response',
      };
    }
    verifyResult = parsed as TurnstileVerifyResponse;
  } catch {
    return {
      ok: false,
      status: 403,
      outcome: 'turnstile_network_error',
    };
  }

  const errorCodes = Array.isArray(verifyResult['error-codes'])
    ? verifyResult['error-codes'].filter(
        (code): code is string => typeof code === 'string',
      )
    : undefined;

  if (verifyResult.success !== true) {
    return {
      ok: false,
      status: 403,
      outcome: 'turnstile_rejected',
      errorCodes,
    };
  }

  if (verifyResult.action !== expectedAction) {
    return {
      ok: false,
      status: 403,
      outcome: 'turnstile_action_mismatch',
    };
  }

  const hostname =
    typeof verifyResult.hostname === 'string'
      ? verifyResult.hostname.trim().toLowerCase()
      : '';
  if (!hostname || !expectedHostnames.has(hostname)) {
    return {
      ok: false,
      status: 403,
      outcome: 'turnstile_hostname_mismatch',
    };
  }

  return { ok: true };
}

async function readBodyWithLimit(
  request: Request,
  maxBytes: number,
): Promise<{ ok: true; text: string } | { ok: false; status: number }> {
  const contentLengthHeader = request.headers.get('content-length');
  if (contentLengthHeader !== null) {
    const declared = Number(contentLengthHeader);
    if (Number.isFinite(declared) && declared > maxBytes) {
      return { ok: false, status: 413 };
    }
  }

  if (!request.body) {
    return { ok: false, status: 400 };
  }

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return { ok: false, status: 413 };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, status: 400 };
  }

  const combined = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  return { ok: true, text: new TextDecoder('utf-8').decode(combined) };
}

function clip(value: string, maxChars: number, suffix = ''): string {
  if (value.length <= maxChars) return value;
  const keep = Math.max(0, maxChars - suffix.length);
  return value.slice(0, keep) + suffix;
}

function readOptionalString(
  obj: Record<string, unknown>,
  key: string,
  maxChars: number,
  suffix = '',
): { ok: true; value: string } | { ok: false; error: string } {
  const raw = obj[key];
  if (raw === undefined || raw === null) {
    return { ok: true, value: '' };
  }
  if (typeof raw !== 'string') {
    return { ok: false, error: `field "${key}" must be a string` };
  }
  return { ok: true, value: clip(raw, maxChars, suffix) };
}

export function validateCrashPayload(
  raw: unknown,
): { ok: true; report: SanitizedCrashReport } | { ok: false; error: string } {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) {
    return { ok: false, error: 'payload must be a JSON object' };
  }
  const obj = raw as Record<string, unknown>;

  const version = readOptionalString(obj, 'version', 64);
  if (!version.ok || !version.value.trim()) {
    return { ok: false, error: 'missing required field "version"' };
  }

  const errorType = readOptionalString(obj, 'errorType', 256);
  if (!errorType.ok || !errorType.value.trim()) {
    return { ok: false, error: 'missing required field "errorType"' };
  }

  const fingerprint = readOptionalString(obj, 'fingerprint', 64);
  if (!fingerprint.ok || !/^[0-9a-f]{8,64}$/i.test(fingerprint.value.trim())) {
    return { ok: false, error: 'invalid required field "fingerprint"' };
  }

  const build = readOptionalString(obj, 'build', 64);
  const platform = readOptionalString(obj, 'platform', 32);
  const language = readOptionalString(obj, 'language', 32);
  const caughtAt = readOptionalString(obj, 'caughtAt', 64);
  const message = readOptionalString(obj, 'message', MAX_MESSAGE_CHARS, '...');
  const stack = readOptionalString(
    obj,
    'stack',
    MAX_STACK_CHARS,
    '\n... (truncated)',
  );
  const log = readOptionalString(
    obj,
    'log',
    MAX_LOG_CHARS,
    '\n... (truncated)',
  );
  const description = readOptionalString(
    obj,
    'description',
    MAX_DESCRIPTION_CHARS,
    '...',
  );
  const contact = readOptionalString(obj, 'contact', MAX_CONTACT_CHARS);

  for (const field of [
    build,
    platform,
    language,
    caughtAt,
    message,
    stack,
    log,
    description,
    contact,
  ]) {
    if (!field.ok) return field;
  }

  return {
    ok: true,
    report: {
      version: version.value.trim(),
      build: (build as { ok: true; value: string }).value.trim(),
      platform: (platform as { ok: true; value: string }).value.trim() || 'web',
      language: (language as { ok: true; value: string }).value.trim(),
      caughtAt: (caughtAt as { ok: true; value: string }).value.trim(),
      errorType: errorType.value.trim(),
      message: (message as { ok: true; value: string }).value,
      stack: (stack as { ok: true; value: string }).value,
      log: (log as { ok: true; value: string }).value,
      fingerprint: fingerprint.value.trim().toLowerCase(),
      description: (description as { ok: true; value: string }).value,
      contact: (contact as { ok: true; value: string }).value,
    },
  };
}

/**
 * Neutralizes `@mentions` and escapes triple backticks so untrusted client
 * strings cannot break out of code blocks or trigger GitHub notifications.
 */
export function sanitizeCodeBlockContent(input: string): string {
  return input
    .replace(/```/g, '`\u200b``')
    .replace(/@([A-Za-z0-9_-]+)/g, '@\u200b$1');
}

export function sanitizeInline(input: string): string {
  return input
    .replace(/[\r\n\t]+/g, ' ')
    .replace(/`/g, "'")
    .replace(/@([A-Za-z0-9_-]+)/g, '@\u200b$1')
    .trim();
}

export function formatGitHubIssue(
  report: SanitizedCrashReport,
  env: Pick<CrashProxyEnv, 'ISSUE_LABELS' | 'INCLUDE_VERSION_LABEL'>,
): { title: string; body: string; labels: string[] } {
  const versionTag = report.build
    ? `${report.version}+${report.build}`
    : report.version;
  const title = clip(
    `[web] ${sanitizeInline(report.errorType)} · ${sanitizeInline(versionTag)} · ${report.fingerprint}`,
    MAX_TITLE_CHARS,
    '...',
  );

  const lines: string[] = [
    '<!-- generated by the SSB Runner web crash proxy -->',
    '',
    `**Platform:** \`${sanitizeInline(report.platform)}\``,
    `**Version:** \`${sanitizeInline(versionTag)}\``,
    `**Error type:** \`${sanitizeInline(report.errorType)}\``,
    `**Fingerprint:** \`${report.fingerprint}\``,
  ];

  if (report.language) {
    lines.push(`**Language:** \`${sanitizeInline(report.language)}\``);
  }
  if (report.caughtAt) {
    lines.push(`**Caught (UTC):** \`${sanitizeInline(report.caughtAt)}\``);
  }

  if (report.description.trim()) {
    lines.push(
      '',
      '## User description',
      '```text',
      sanitizeCodeBlockContent(report.description.trim()),
      '```',
    );
  }

  if (report.contact.trim()) {
    lines.push(
      '',
      '## Contact',
      '```text',
      sanitizeCodeBlockContent(report.contact.trim()),
      '```',
    );
  }

  lines.push(
    '',
    '## Error',
    '```text',
    sanitizeCodeBlockContent(report.message || 'unavailable'),
    '```',
    '',
    '## Stack trace',
    '```text',
    sanitizeCodeBlockContent(report.stack || 'unavailable'),
    '```',
    '',
    '## Diagnostic log tail',
    '```text',
    sanitizeCodeBlockContent(report.log || 'unavailable'),
    '```',
  );

  const labels = (env.ISSUE_LABELS ?? 'web-crash')
    .split(',')
    .map((label) => label.trim())
    .filter(Boolean);

  if (
    env.INCLUDE_VERSION_LABEL === 'true' &&
    /^[0-9A-Za-z._-]{1,32}$/.test(report.version)
  ) {
    const versionLabel = report.version.startsWith('v')
      ? report.version
      : `v${report.version}`;
    if (!labels.includes(versionLabel)) {
      labels.push(versionLabel);
    }
  }

  return {
    title,
    body: lines.join('\n'),
    labels,
  };
}

async function hashClientKey(rawIp: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(rawIp),
  );
  const bytes = new Uint8Array(digest);
  let hex = '';
  for (let i = 0; i < 8; i++) {
    hex += (bytes[i] ?? 0).toString(16).padStart(2, '0');
  }
  return `ip:${hex}`;
}

async function checkRateLimits(
  request: Request,
  env: CrashProxyEnv,
): Promise<boolean> {
  if (!env.CRASH_LIMIT_BURST && !env.CRASH_LIMIT_MINUTE) {
    return true;
  }

  const rawIp = getClientIp(request) ?? 'unknown';
  const key = await hashClientKey(rawIp);

  if (env.CRASH_LIMIT_BURST) {
    const burst = await env.CRASH_LIMIT_BURST.limit({ key });
    if (!burst.success) return false;
  }
  if (env.CRASH_LIMIT_MINUTE) {
    const minute = await env.CRASH_LIMIT_MINUTE.limit({ key });
    if (!minute.success) return false;
  }
  return true;
}

export async function handleCrashRequest(
  request: Request,
  env: CrashProxyEnv,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  if (request.method !== 'POST') {
    logEvent({ outcome: 'method_not_allowed', status: 405 });
    return jsonResponse({ error: 'method_not_allowed' }, 405, {
      allow: 'POST',
    });
  }

  const allowedOrigins = parseAllowedOrigins(env.ALLOWED_ORIGINS);
  const origin = normalizeOrigin(request.headers.get('origin') ?? '');
  const secFetchSite = request.headers.get('sec-fetch-site')?.trim() ?? '';
  if (
    !origin ||
    !allowedOrigins.has(origin) ||
    secFetchSite !== 'same-origin'
  ) {
    logEvent({ outcome: 'forbidden_origin', status: 403 });
    return jsonResponse({ error: 'forbidden' }, 403);
  }

  const contentType = request.headers.get('content-type') ?? '';
  if (!contentType.toLowerCase().startsWith('application/json')) {
    logEvent({ outcome: 'unsupported_media_type', status: 415 });
    return jsonResponse({ error: 'unsupported_media_type' }, 415);
  }

  const withinLimit = await checkRateLimits(request, env);
  if (!withinLimit) {
    logEvent({ outcome: 'rate_limited', status: 429 });
    return jsonResponse({ error: 'rate_limited' }, 429, {
      'retry-after': '60',
    });
  }

  const bodyRead = await readBodyWithLimit(request, MAX_BODY_BYTES);
  if (!bodyRead.ok) {
    logEvent({
      outcome: bodyRead.status === 413 ? 'payload_too_large' : 'invalid_body',
      status: bodyRead.status,
    });
    return jsonResponse(
      { error: bodyRead.status === 413 ? 'payload_too_large' : 'invalid_body' },
      bodyRead.status,
    );
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(bodyRead.text);
  } catch {
    logEvent({ outcome: 'invalid_json', status: 400 });
    return jsonResponse({ error: 'invalid_json' }, 400);
  }

  const validation = validateCrashPayload(parsed);
  if (!validation.ok) {
    logEvent({ outcome: 'invalid_payload', status: 400 });
    return jsonResponse({ error: validation.error }, 400);
  }

  const turnstileRequired =
    env.TURNSTILE_REQUIRED?.trim().toLowerCase() !== 'false';
  if (turnstileRequired) {
    const turnstileToken = extractTurnstileToken(request, parsed);
    if (!turnstileToken) {
      logEvent({ outcome: 'turnstile_missing', status: 403 });
      return jsonResponse({ error: 'turnstile_required' }, 403);
    }

    const turnstileCheck = await verifyTurnstileToken(
      turnstileToken,
      getClientIp(request),
      env,
      fetchImpl,
    );
    if (!turnstileCheck.ok) {
      logEvent({
        outcome: turnstileCheck.outcome,
        status: turnstileCheck.status,
        ...(turnstileCheck.errorCodes && turnstileCheck.errorCodes.length > 0
          ? { turnstileErrors: turnstileCheck.errorCodes }
          : {}),
      });
      return jsonResponse(
        {
          error:
            turnstileCheck.status === 503
              ? 'service_unavailable'
              : 'turnstile_failed',
        },
        turnstileCheck.status,
      );
    }
  }

  const { report } = validation;
  const dedupKey = `fp:${report.fingerprint}`;

  if (env.CRASH_DEDUP_KV) {
    try {
      const existingUrl = await env.CRASH_DEDUP_KV.get(dedupKey);
      if (existingUrl) {
        logEvent({
          outcome: 'duplicate',
          status: 200,
          fingerprint: report.fingerprint,
          version: report.version,
          kvStatus: 'hit',
        });
        return jsonResponse({ duplicate: true, issueUrl: existingUrl }, 200);
      }
    } catch {
      logEvent({
        outcome: 'kv_read_degraded',
        fingerprint: report.fingerprint,
        kvStatus: 'error',
      });
    }
  }

  const token = env.GITHUB_TOKEN?.trim();
  const repo = env.GITHUB_REPO?.trim();
  if (!token || !repo || !/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repo)) {
    logEvent({ outcome: 'misconfigured', status: 503 });
    return jsonResponse({ error: 'service_unavailable' }, 503);
  }

  const issue = formatGitHubIssue(report, env);
  const startedAt = Date.now();
  let ghResponse: Response;
  try {
    ghResponse = await fetchImpl(
      `https://api.github.com/repos/${repo}/issues`,
      {
        method: 'POST',
        headers: {
          authorization: `Bearer ${token}`,
          accept: 'application/vnd.github+json',
          'x-github-api-version': GITHUB_API_VERSION,
          'user-agent': 'ssb-runner-crash-proxy',
          'content-type': 'application/json; charset=utf-8',
        },
        body: JSON.stringify(issue),
        signal: AbortSignal.timeout(GITHUB_TIMEOUT_MS),
      },
    );
  } catch {
    logEvent({
      outcome: 'github_network_error',
      status: 502,
      fingerprint: report.fingerprint,
      version: report.version,
      githubMs: Date.now() - startedAt,
    });
    return jsonResponse({ error: 'upstream_unavailable' }, 502);
  }

  const githubMs = Date.now() - startedAt;
  if (!ghResponse.ok) {
    logEvent({
      outcome: 'github_rejected',
      status: 502,
      fingerprint: report.fingerprint,
      version: report.version,
      githubStatus: ghResponse.status,
      githubMs,
    });
    return jsonResponse({ error: 'upstream_rejected' }, 502);
  }

  let issueUrl: string | null = null;
  try {
    const ghBody = (await ghResponse.json()) as { html_url?: unknown };
    if (typeof ghBody.html_url === 'string') {
      issueUrl = ghBody.html_url;
    }
  } catch {
    // Issue was created even if response parsing failed.
  }

  let kvStatus = env.CRASH_DEDUP_KV ? 'written' : 'disabled';
  if (env.CRASH_DEDUP_KV && issueUrl) {
    try {
      await env.CRASH_DEDUP_KV.put(dedupKey, issueUrl, {
        expirationTtl: DEDUP_TTL_SECONDS,
      });
    } catch {
      kvStatus = 'write_degraded';
    }
  }

  logEvent({
    outcome: 'created',
    status: 201,
    fingerprint: report.fingerprint,
    version: report.version,
    githubStatus: ghResponse.status,
    githubMs,
    kvStatus,
  });

  return jsonResponse({ duplicate: false, issueUrl }, 201);
}

export default {
  async fetch(request: Request, env: CrashProxyEnv): Promise<Response> {
    return handleCrashRequest(request, env);
  },
} satisfies ExportedHandler<CrashProxyEnv>;
