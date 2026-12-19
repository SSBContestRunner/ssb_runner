// Worker dependency container, router and security response finalization.

import {
  handleAdminSampling,
  handleAdminSupply,
  handleApproveApproval,
  handleCreateApproval,
  handleListApprovals,
  handleListAudit,
  handleQuarantineQueue,
  handleRejectApproval,
} from './admin/service.ts';
import { type AppConfig, parseConfig } from './config.ts';
import { loadEffectiveFlags } from './domain/flags.ts';
import { createR2External } from './external/r2.ts';
import type { ExternalAdapters } from './external/types.ts';
import {
  type Clock,
  createRequestId,
  defaultIp,
  defaultLogSink,
  type RequestContext,
  requestAsn,
  requestOrigin,
  systemClock,
} from './http/context.ts';
import {
  jsonResponse,
  ProblemError,
  problem,
  problemFromError,
} from './http/problem.ts';
import {
  type AppRuntime,
  type Deps,
  MemoryPublicCache,
  type PublicCache,
  type TurnstileVerifier,
} from './http/runtime.ts';
import { corsHeadersFor, preflightResponse } from './http/security.ts';
import {
  handleChallenge,
  handleConsent,
  handleMe,
  handleRecoveryCodeRotate,
  handleRegister,
  handleTokenRecover,
  handleTokenRevoke,
  handleTokenRotate,
} from './identity/service.ts';
import {
  handleMyLeaderboard,
  handlePublicLeaderboard,
} from './leaderboard/query.ts';
import {
  handleCallsignChange,
  handleClaimCreate,
  handleDeleteCancel,
  handleDeleteRequest,
  handlePrivacy,
  handleUserRunVisibility,
} from './lifecycle/privacy.ts';
import { reconcileAfterRestore } from './ops/reconcile.ts';
import { runScheduledMaintenance } from './ops/scheduled.ts';
import { RUN_ID_RE, TICKET_ID_RE } from './protocol/constants.ts';
import { handleGetResult, handleGetRunDetail } from './settlement/results.ts';
import { handleSubmitResult } from './submission/service.ts';
import {
  handleAbandonTicket,
  handleIssueTicket,
  handleStartTicket,
} from './tickets/service.ts';
import type { TrustRuntime } from './trust/manifest.ts';
import type {
  ExecutionContext,
  LeaderboardEnv,
  WorkerHandler,
} from './types.ts';

export interface WorkerDeps extends Partial<Deps> {
  cache?: PublicCache;
}

interface InternalDeps {
  clock: Clock;
  logger: Deps['logger'];
  turnstile?: TurnstileVerifier;
  cache: PublicCache;
  external?: Partial<ExternalAdapters>;
  onIntegrityIncident?: (kind: string) => void;
}

function buildDeps(overrides: WorkerDeps): InternalDeps {
  const clock = overrides.clock ?? systemClock;
  return {
    clock,
    logger: overrides.logger ?? defaultLogSink,
    turnstile: overrides.turnstile,
    cache: overrides.cache ?? new MemoryPublicCache(clock),
    external: overrides.external,
    onIntegrityIncident: overrides.onIntegrityIncident,
  };
}

function buildTrustRuntime(env: LeaderboardEnv): TrustRuntime {
  return {
    packs: env.LEADERBOARD_PACKS,
    verifyCache: new Map<string, boolean>(),
    packCache: new Map<string, { pack: unknown }>(),
  };
}

function resolveExternal(
  env: LeaderboardEnv,
  deps: InternalDeps,
): ExternalAdapters {
  const r2 = createR2External({
    LEADERBOARD_LEDGER: env.LEADERBOARD_LEDGER,
    LEADERBOARD_SECURITY_LOG: env.LEADERBOARD_SECURITY_LOG,
    LEADERBOARD_SETTLEMENT_LOG: env.LEADERBOARD_SETTLEMENT_LOG,
  });
  return {
    issueLedger: deps.external?.issueLedger ?? r2.issueLedger,
    securityLog: deps.external?.securityLog ?? r2.securityLog,
    settlementLog: deps.external?.settlementLog ?? r2.settlementLog,
  };
}

function envComplete(env: LeaderboardEnv): boolean {
  return Boolean(
    env.LEADERBOARD_DB &&
      env.LEADERBOARD_PACKS &&
      env.LEADERBOARD_DETAILS &&
      env.LEADERBOARD_LEDGER &&
      env.LEADERBOARD_SECURITY_LOG &&
      env.LEADERBOARD_SETTLEMENT_LOG,
  );
}

function makeContext(request: Request, now: number): RequestContext {
  const url = new URL(request.url);
  return {
    requestId: createRequestId(),
    now,
    method: request.method.toUpperCase(),
    url,
    path: url.pathname,
    routeTemplate: 'unmatched',
    ip: defaultIp(request),
    asn: requestAsn(request),
    origin: requestOrigin(request),
  };
}

function finalizeResponse(
  response: Response,
  config: AppConfig | null,
  origin: string | null,
): Response {
  if (!response.headers.has('cache-control')) {
    response.headers.set('cache-control', 'no-store');
  }
  response.headers.set('x-content-type-options', 'nosniff');
  response.headers.set('referrer-policy', 'no-referrer');
  if (config) {
    const cors = corsHeadersFor(config, origin);
    for (const [key, value] of Object.entries(cors)) {
      if (!response.headers.has(key)) response.headers.set(key, value);
    }
  }
  return response;
}

function createRuntime(
  env: LeaderboardEnv,
  config: AppConfig,
  ctx: RequestContext,
  deps: InternalDeps,
  trustRuntime: TrustRuntime,
): AppRuntime {
  return {
    envex: env as Record<string, unknown>,
    config,
    db: env.LEADERBOARD_DB,
    packs: env.LEADERBOARD_PACKS,
    details: env.LEADERBOARD_DETAILS,
    archive: env.LEADERBOARD_ARCHIVE,
    external: resolveExternal(env, deps),
    trustRuntime,
    deps: {
      clock: deps.clock,
      logger: deps.logger,
      turnstile: deps.turnstile,
      cache: deps.cache,
      external: deps.external,
      onIntegrityIncident: deps.onIntegrityIncident,
    },
    now: ctx.now,
    ctx,
  };
}

async function handleHealth(
  env: LeaderboardEnv,
  config: AppConfig | null,
): Promise<Response> {
  if (!config || !env.LEADERBOARD_DB) {
    return jsonResponse({ ok: true, readonly: true }, 200);
  }
  try {
    const flags = await loadEffectiveFlags(env.LEADERBOARD_DB, config);
    return jsonResponse({ ok: true, readonly: flags.readonly }, 200);
  } catch {
    return jsonResponse({ ok: true, readonly: true }, 200);
  }
}

interface Routed {
  template: string;
  response: Response;
}

const PREFIX = '/api/lb/v1';

async function route(
  runtime: AppRuntime,
  request: Request,
): Promise<Routed | null> {
  const method = request.method.toUpperCase();
  const path = runtime.ctx.path;
  if (!path.startsWith(PREFIX)) return null;
  const rest = path.slice(PREFIX.length) || '/';
  const segments = rest.split('/').filter((s) => s.length > 0);

  const routeKey = `${method} ${rest}`;
  const templateOf = (template: string): string => `${method} ${template}`;
  void routeKey;

  if (segments.length === 1 && segments[0] === 'health' && method === 'GET') {
    return {
      template: templateOf('/api/lb/v1/health'),
      response: await handleHealth(
        runtime.envex as unknown as LeaderboardEnv,
        runtime.config,
      ),
    };
  }

  // Identity / session routes
  if (method === 'POST' && rest === '/players/challenge') {
    return {
      template: templateOf('/api/lb/v1/players/challenge'),
      response: await handleChallenge(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/players') {
    return {
      template: templateOf('/api/lb/v1/players'),
      response: await handleRegister(runtime, request),
    };
  }
  if (method === 'GET' && rest === '/me') {
    return {
      template: templateOf('/api/lb/v1/me'),
      response: await handleMe(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/consent') {
    return {
      template: templateOf('/api/lb/v1/me/consent'),
      response: await handleConsent(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/privacy') {
    return {
      template: templateOf('/api/lb/v1/me/privacy'),
      response: await handlePrivacy(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/token/rotate') {
    return {
      template: templateOf('/api/lb/v1/me/token/rotate'),
      response: await handleTokenRotate(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/token/revoke') {
    return {
      template: templateOf('/api/lb/v1/me/token/revoke'),
      response: await handleTokenRevoke(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/token/recover') {
    return {
      template: templateOf('/api/lb/v1/me/token/recover'),
      response: await handleTokenRecover(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/recovery-code/rotate') {
    return {
      template: templateOf('/api/lb/v1/me/recovery-code/rotate'),
      response: await handleRecoveryCodeRotate(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/callsign') {
    return {
      template: templateOf('/api/lb/v1/me/callsign'),
      response: await handleCallsignChange(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/callsign/claim') {
    return {
      template: templateOf('/api/lb/v1/me/callsign/claim'),
      response: await handleClaimCreate(runtime, request),
    };
  }
  if (method === 'DELETE' && rest === '/me') {
    return {
      template: templateOf('/api/lb/v1/me'),
      response: await handleDeleteRequest(runtime, request),
    };
  }
  if (method === 'POST' && rest === '/me/delete/cancel') {
    return {
      template: templateOf('/api/lb/v1/me/delete/cancel'),
      response: await handleDeleteCancel(runtime, request),
    };
  }
  if (
    method === 'POST' &&
    segments.length === 4 &&
    segments[0] === 'me' &&
    segments[1] === 'runs' &&
    (segments[3] === 'hide' || segments[3] === 'unhide') &&
    RUN_ID_RE.test(segments[2] ?? '')
  ) {
    const runId = segments[2] ?? '';
    const visibility = segments[3] === 'hide' ? 'hidden' : 'public';
    return {
      template: templateOf('/api/lb/v1/me/runs/{runId}/' + segments[3]),
      response: await handleUserRunVisibility(
        runtime,
        request,
        runId,
        visibility,
      ),
    };
  }

  // Tickets
  if (method === 'POST' && rest === '/tickets') {
    return {
      template: templateOf('/api/lb/v1/tickets'),
      response: await handleIssueTicket(runtime, request),
    };
  }
  if (
    method === 'POST' &&
    segments.length === 3 &&
    segments[0] === 'tickets' &&
    (segments[2] === 'start' || segments[2] === 'abandon')
  ) {
    const ticketId = segments[1] ?? '';
    if (!TICKET_ID_RE.test(ticketId)) {
      throw new ProblemError(404, 'not_found');
    }
    const template = templateOf(`/api/lb/v1/tickets/{ticketId}/${segments[2]}`);
    if (segments[2] === 'start') {
      return {
        template,
        response: await handleStartTicket(runtime, request, ticketId),
      };
    }
    return {
      template,
      response: await handleAbandonTicket(runtime, request, ticketId),
    };
  }

  // Runs
  if (
    segments.length === 3 &&
    segments[0] === 'runs' &&
    segments[2] === 'result'
  ) {
    const runId = segments[1] ?? '';
    if (method === 'POST') {
      return {
        template: templateOf('/api/lb/v1/runs/{runId}/result'),
        response: await handleSubmitResult(runtime, request, runId),
      };
    }
    if (method === 'GET') {
      return {
        template: templateOf('/api/lb/v1/runs/{runId}/result'),
        response: await handleGetResult(runtime, request, runId),
      };
    }
  }
  if (method === 'GET' && segments.length === 2 && segments[0] === 'runs') {
    return {
      template: templateOf('/api/lb/v1/runs/{runId}'),
      response: await handleGetRunDetail(runtime, request, segments[1] ?? ''),
    };
  }

  // Leaderboards
  if (method === 'GET' && rest === '/leaderboards') {
    return {
      template: templateOf('/api/lb/v1/leaderboards'),
      response: await handlePublicLeaderboard(runtime, request),
    };
  }
  if (method === 'GET' && rest === '/leaderboards/mine') {
    return {
      template: templateOf('/api/lb/v1/leaderboards/mine'),
      response: await handleMyLeaderboard(runtime, request),
    };
  }

  // Admin
  if (segments[0] === 'admin') {
    if (method === 'POST' && rest === '/admin/approvals') {
      return {
        template: templateOf('/api/lb/v1/admin/approvals'),
        response: await handleCreateApproval(runtime, request),
      };
    }
    if (method === 'GET' && rest === '/admin/approvals') {
      return {
        template: templateOf('/api/lb/v1/admin/approvals'),
        response: await handleListApprovals(runtime, request),
      };
    }
    if (
      method === 'POST' &&
      segments.length === 4 &&
      segments[1] === 'approvals' &&
      (segments[3] === 'approve' || segments[3] === 'reject')
    ) {
      const approvalId = segments[2] ?? '';
      return {
        template: templateOf(`/api/lb/v1/admin/approvals/{id}/${segments[3]}`),
        response:
          segments[3] === 'approve'
            ? await handleApproveApproval(runtime, request, approvalId)
            : await handleRejectApproval(runtime, request, approvalId),
      };
    }
    if (method === 'GET' && rest === '/admin/audit') {
      return {
        template: templateOf('/api/lb/v1/admin/audit'),
        response: await handleListAudit(runtime, request),
      };
    }
    if (method === 'GET' && rest === '/admin/quarantine') {
      return {
        template: templateOf('/api/lb/v1/admin/quarantine'),
        response: await handleQuarantineQueue(runtime, request),
      };
    }
    if (method === 'GET' && rest === '/admin/supply') {
      return {
        template: templateOf('/api/lb/v1/admin/supply'),
        response: await handleAdminSupply(runtime, request),
      };
    }
    if (method === 'GET' && rest === '/admin/sampling') {
      return {
        template: templateOf('/api/lb/v1/admin/sampling'),
        response: await handleAdminSampling(runtime, request),
      };
    }
    if (method === 'POST' && rest === '/admin/reconcile') {
      await import('./admin/auth.ts').then(({ requireAdmin }) =>
        requireAdmin(runtime, request),
      );
      const report = await reconcileAfterRestore(runtime);
      return {
        template: templateOf('/api/lb/v1/admin/reconcile'),
        response: jsonResponse(report, 200),
      };
    }
  }

  return null;
}

export function createWorker(overrides: WorkerDeps = {}): WorkerHandler {
  const deps = buildDeps(overrides);
  const trustRuntimeCache = new WeakMap<object, TrustRuntime>();

  const fetchHandler = async (
    request: Request,
    env: LeaderboardEnv,
    _ctx?: ExecutionContext,
  ): Promise<Response> => {
    const now = deps.clock.now();
    const ctx = makeContext(request, now);
    const configResult = parseConfig(env as Record<string, unknown>);
    const config = configResult.ok ? configResult.config : null;
    let routeTemplate = 'unmatched';
    let errorCode: string | undefined;
    let response: Response;
    try {
      const url = new URL(request.url);
      if (
        request.method.toUpperCase() === 'GET' &&
        (url.pathname === '/api/lb/v1/health' || url.pathname === '/health')
      ) {
        routeTemplate = 'GET /api/lb/v1/health';
        ctx.routeTemplate = routeTemplate;
        response = await handleHealth(env, config);
      } else if (!config) {
        errorCode = 'service_unavailable';
        response = problem(503, 'service_unavailable');
      } else if (!envComplete(env)) {
        errorCode = 'service_unavailable';
        response = problem(503, 'service_unavailable');
      } else if (request.method.toUpperCase() === 'OPTIONS') {
        routeTemplate = 'OPTIONS *';
        ctx.routeTemplate = routeTemplate;
        response = preflightResponse(config, ctx.origin);
      } else {
        let trustRuntime = trustRuntimeCache.get(env as object);
        if (!trustRuntime) {
          trustRuntime = buildTrustRuntime(env);
          trustRuntimeCache.set(env as object, trustRuntime);
        }
        const runtime = createRuntime(env, config, ctx, deps, trustRuntime);
        const routed = await route(runtime, request);
        if (!routed) {
          errorCode = 'not_found';
          response = problem(404, 'not_found');
        } else {
          routeTemplate = routed.template;
          ctx.routeTemplate = routeTemplate;
          response = routed.response;
        }
      }
    } catch (err) {
      if (err instanceof ProblemError) {
        errorCode = err.code;
        response = problemFromError(err);
      } else {
        errorCode = 'internal_error';
        response = problem(500, 'internal_error');
      }
    }
    const finalized = finalizeResponse(response, config, ctx.origin);
    try {
      deps.logger({
        requestId: ctx.requestId,
        routeTemplate,
        method: ctx.method,
        status: finalized.status,
        code: errorCode,
        durationMs: Math.max(0, deps.clock.now() - now),
      });
    } catch {
      // logging must never affect responses
    }
    return finalized;
  };

  const scheduledHandler = async (
    event: { scheduledTime: number; cron: string },
    env: LeaderboardEnv,
    _ctx?: ExecutionContext,
  ): Promise<void> => {
    const configResult = parseConfig(env as Record<string, unknown>);
    if (!configResult.ok || !envComplete(env)) {
      deps.logger({
        requestId: createRequestId(),
        routeTemplate: 'scheduled',
        method: 'SCHEDULED',
        status: 503,
        code: 'service_unavailable',
        durationMs: 0,
      });
      return;
    }
    const now = overrides.clock
      ? deps.clock.now()
      : event.scheduledTime || deps.clock.now();
    const ctx = makeContext(
      new Request('https://internal.invalid/scheduled', { method: 'GET' }),
      now,
    );
    ctx.routeTemplate = 'scheduled';
    let trustRuntime = trustRuntimeCache.get(env as object);
    if (!trustRuntime) {
      trustRuntime = buildTrustRuntime(env);
      trustRuntimeCache.set(env as object, trustRuntime);
    }
    const runtime = createRuntime(
      env,
      configResult.config,
      ctx,
      deps,
      trustRuntime,
    );
    try {
      const report = await runScheduledMaintenance(runtime);
      deps.logger({
        requestId: ctx.requestId,
        routeTemplate: 'scheduled',
        method: 'SCHEDULED',
        status: 200,
        durationMs: 0,
        counts: {
          purged: report.purge?.purgedPlayers ?? 0,
          outboxConfirmed: report.outbox?.confirmed ?? 0,
          alerts: report.alerts.length,
        },
      });
    } catch {
      deps.logger({
        requestId: ctx.requestId,
        routeTemplate: 'scheduled',
        method: 'SCHEDULED',
        status: 500,
        code: 'internal_error',
        durationMs: 0,
      });
    }
  };

  return { fetch: fetchHandler, scheduled: scheduledHandler };
}
