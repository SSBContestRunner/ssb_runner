# Leaderboard Worker (`ssb-runner-leaderboard`)

Cloudflare Worker backend implementing Protocol v1 for the v0.5.0 online leaderboard.
Runtime code lives in `src/`; D1 migrations in `migrations/`; tests and harness in `test/`.

## Entrypoints

- `src/index.ts` — public runtime Worker (`fetch` + `scheduled`), routed under
  `/api/lb/v1/*`.
- `src/ingest.ts` — narrow seed-pool ingest Worker (`wrangler.ingest.jsonc`) exposing only
  `POST /api/lb/ingest/v1/seed-pool/batches` with a separate `INGEST_TOKEN` Bearer secret.
  Writes only `seed_pool` and `seed_pool_batches`.
- `src/app.ts` — dependency container (`createWorker(deps)` for injected clock, log sink,
  Turnstile verifier, cache and external log adapters), router, CORS/security headers and
  structured logging.

## Modules

| Area | Modules |
|---|---|
| Protocol (pure, no I/O) | `protocol/lbc1.ts`, `protocol/callsign.ts`, `protocol/pack.ts`, `protocol/scoring.ts`, `protocol/timeline.ts`, `protocol/board.ts`, `protocol/constants.ts`, `protocol/crypto.ts` |
| Config/trust/packs | `config.ts`, `trust/trust.ts`, `trust/manifest.ts`, `packs/packs.ts`, `domain/continent.ts` |
| Storage | `db/client.ts`, `db/migrate.ts`, `migrations/0001_init.sql`, `migrations/0002_ops_indexes.sql` |
| External logs | `external/types.ts`, `external/memory.ts` (tests), `external/r2.ts` (append-only R2 adapters) |
| HTTP | `http/context.ts`, `http/body.ts`, `http/auth.ts`, `http/security.ts`, `http/problem.ts`, `http/rateLimit.ts`, `http/runtime.ts` |
| Identity/tickets | `identity/pow.ts`, `identity/service.ts`, `tickets/quota.ts`, `tickets/supply.ts`, `tickets/service.ts` |
| Submission/settlement | `submission/parse.ts`, `submission/service.ts`, `settlement/risk.ts`, `settlement/details.ts`, `settlement/summary.ts`, `settlement/reject.ts`, `settlement/settle.ts`, `settlement/results.ts` |
| Leaderboard | `leaderboard/recompute.ts` (canonical set-based SQL), `leaderboard/query.ts` |
| Lifecycle/admin/ops | `lifecycle/callsign.ts`, `lifecycle/recovery.ts`, `lifecycle/privacy.ts`, `lifecycle/purge.ts`, `admin/auth.ts` (Access JWT), `admin/actions.ts`, `admin/service.ts`, `admin/queue.ts`, `ops/reconcile.ts`, `ops/scheduled.ts` |

## Configuration

`wrangler.jsonc` defines stable and nightly environments with separate D1 ids, R2 buckets,
trust config and host values. All deployable secrets are Cloudflare secrets, never vars:

- `LB_SERVER_SECRET` (required; >= 32 chars): HMAC keys for PoW, rate/tombstone/player-ref
  HMACs and settlement summary encryption.
- `TURNSTILE_SECRET` (when `TURNSTILE_REQUIRED=true` on the Web host).
- `INGEST_TOKEN` (ingest Worker only).

`parseConfig` is fail-closed: missing/invalid trust config, version bindings, `MIN` floor,
algorithm whitelist, timing constants or flags cause every API route (except health) to
return `503 service_unavailable`.

Host modes: `HOST_MODE=web` serves the same-origin Web entry (cookie session, CSRF,
Origin checks); `HOST_MODE=desktop` must be deployed on a separate host that Web origins
cannot read (`ALLOWED_ORIGINS` empty).

## Migrations

Migrations are forward-only and guarded by `PRAGMA user_version`. Local/test runner:
`src/db/migrate.ts` (`applyMigrations(db)`), used by the `node:sqlite` harness. Deploy with
`wrangler d1 migrations apply LEADERBOARD_DB -c leaderboard/wrangler.jsonc` (after reviewing
the SQL) before deploying Worker code that depends on new columns.

## Tests

```sh
cd deploy/cloudflare
npm run typecheck
npm run test:leaderboard
npm run test:config
```

Tests use `node:test`, `node:sqlite`-backed D1, in-memory R2, in-memory external logs with
fault injection, a fixed clock, the frozen shared fixtures in `fixtures/leaderboard/v1/`
and synthetic signed packs/manifests. See `docs/ops/leaderboard/acceptance-matrix.md`.
