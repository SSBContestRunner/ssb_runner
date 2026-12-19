// Unified problem+json responses (RFC 9457 shape, Protocol v1 §6.2).

export const PROBLEM_TYPE_BASE = 'https://ssbrunner.com/lb/problems/';

export const PROBLEM_TITLES: Record<string, string> = {
  unauthorized: 'Unauthorized',
  forbidden: 'Forbidden',
  not_found: 'Not Found',
  csrf_failed: 'CSRF Check Failed',
  invalid_origin: 'Invalid Origin',
  malformed_payload: 'Malformed Payload',
  malformed_attempts_exceeded: 'Malformed Attempts Exceeded',
  payload_too_large: 'Payload Too Large',
  unsupported_media_type: 'Unsupported Media Type',
  unsupported_consent_version: 'Unsupported Consent Version',
  invalid_callsign: 'Invalid Callsign',
  callsign_taken: 'Callsign Taken',
  callsign_cooldown: 'Callsign Cooldown',
  callsign_unchanged: 'Callsign Unchanged',
  recovery_code_invalid: 'Recovery Code Invalid',
  invalid_credentials: 'Invalid Credentials',
  pow_invalid: 'Proof of Work Invalid',
  pow_expired: 'Proof of Work Expired',
  turnstile_failed: 'Turnstile Failed',
  account_pending_deletion: 'Account Pending Deletion',
  account_banned: 'Account Banned',
  claim_only_account: 'Claim-only Account',
  run_payload_conflict: 'Run Payload Conflict',
  run_mismatch: 'Run Mismatch',
  abandoned: 'Ticket Abandoned',
  ticket_expired: 'Ticket Expired',
  ticket_voided: 'Ticket Voided',
  ticket_not_ready: 'Ticket Not Ready',
  ticket_already_consumed: 'Ticket Already Consumed',
  ticket_binding_conflict: 'Ticket Binding Conflict',
  open_ticket_exists: 'Open Ticket Exists',
  player_quota_exhausted: 'Player Quota Exhausted',
  budget_exhausted: 'Budget Exhausted',
  pool_exhausted: 'Pool Exhausted',
  supply_restricted: 'Supply Restricted',
  semantic_rejection: 'Semantic Rejection',
  manifest_untrusted: 'Manifest Untrusted',
  pack_integrity_failed: 'Pack Integrity Failed',
  not_committed: 'Not Committed',
  outcome_unknown: 'Outcome Unknown',
  pending: 'Pending',
  rate_limited: 'Rate Limited',
  service_frozen: 'Service Frozen',
  service_unavailable: 'Service Unavailable',
  internal_error: 'Internal Error',
  detail_unavailable: 'Detail Unavailable',
  detail_expired: 'Detail Expired',
  invalid_query: 'Invalid Query',
  claim_exists: 'Claim Already Pending',
  claim_conflict: 'Claim Conflict',
  approval_conflict: 'Approval Conflict',
  approval_forbidden: 'Approval Forbidden',
  approval_expired: 'Approval Expired',
  not_pending: 'Not Pending',
  action_failed: 'Action Failed',
  conflict: 'Conflict',
  invalid_ingest_batch: 'Invalid Ingest Batch',
  duplicate_pack_hash: 'Duplicate Pack Hash',
  duplicate_pick_rank: 'Duplicate Pick Rank',
  seed_pool_conflict: 'Seed Pool Conflict',
};

export interface ProblemOptions {
  detail?: string;
  retryAfter?: number;
  extra?: Record<string, unknown>;
}

export class ProblemError extends Error {
  readonly status: number;
  readonly code: string;
  readonly detail?: string;
  readonly retryAfter?: number;
  readonly extra?: Record<string, unknown>;
  readonly headers?: Record<string, string>;

  constructor(
    status: number,
    code: string,
    options: ProblemOptions & { headers?: Record<string, string> } = {},
  ) {
    super(options.detail ?? code);
    this.name = 'ProblemError';
    this.status = status;
    this.code = code;
    this.detail = options.detail;
    this.retryAfter = options.retryAfter;
    this.extra = options.extra;
    this.headers = options.headers;
  }
}

export function buildProblemBody(
  status: number,
  code: string,
  options: ProblemOptions = {},
): Record<string, unknown> {
  const body: Record<string, unknown> = {
    type: `${PROBLEM_TYPE_BASE}${code}`,
    code,
    title: PROBLEM_TITLES[code] ?? code,
    status,
  };
  if (options.detail !== undefined) body.detail = options.detail;
  if (options.retryAfter !== undefined) body.retryAfter = options.retryAfter;
  if (options.extra) {
    for (const [key, value] of Object.entries(options.extra)) {
      if (!(key in body)) body[key] = value;
    }
  }
  return body;
}

export function problem(
  status: number,
  code: string,
  options: ProblemOptions = {},
): Response {
  const headers: Record<string, string> = {
    'content-type': 'application/problem+json; charset=utf-8',
  };
  if (options.retryAfter !== undefined) {
    headers['retry-after'] = String(options.retryAfter);
  }
  if (options.extra?.headers && typeof options.extra.headers === 'object') {
    // Headers are passed explicitly via the response wrapper; ignore here.
  }
  return new Response(JSON.stringify(buildProblemBody(status, code, options)), {
    status,
    headers,
  });
}

export function problemFromError(error: ProblemError): Response {
  const response = problem(error.status, error.code, {
    detail: error.detail,
    retryAfter: error.retryAfter,
    extra: error.extra,
  });
  if (error.headers) {
    for (const [key, value] of Object.entries(error.headers)) {
      response.headers.set(key, value);
    }
  }
  return response;
}

export function jsonResponse(
  body: unknown,
  status = 200,
  headers: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      ...headers,
    },
  });
}

export function pendingResponse(retryAfter = 30): Response {
  return jsonResponse({ state: 'pending', retryAfter }, 202, {
    'retry-after': String(retryAfter),
  });
}
