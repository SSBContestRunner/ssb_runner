# Leaderboard Backend Acceptance Matrix

## Local verification commands

Run from `deploy/cloudflare/` (`node_modules` linked/installed):

```sh
npm run typecheck            # crash-proxy + leaderboard tsconfig (strict)
npm run test:config          # wrangler config invariants incl. leaderboard
npm run test:leaderboard     # all Worker suites on node:test + node:sqlite D1 harness
npx biome ci .               # formatting + lint
npm test                     # existing Cloudflare suites + leaderboard
```

Suites (`leaderboard/test/`):

| Suite | Coverage |
|---|---|
| `vectors.test.ts` | Shared frozen fixtures: normalization, pack bytes/hashes, payload hashes, scoring, timeline, board/window keys, manifest signature/trust policy, error-matrix presence. |
| `migrations.test.ts` | Empty -> latest, forward-only v1->latest upgrade, idempotent re-apply, schema/enums/indexes/constraints, EXPLAIN index usage. |
| `http.test.ts` | Problem+json shape, security headers, CORS exact origin, Cookie Origin+CSRF double-submit, body limits (missing length / chunked / encoding / 256 KiB), strict JSON, log redaction, fail-closed config. |
| `identity.test.ts` | Web cookie-only vs desktop Bearer host modes, PoW/Turnstile, budgets, rotate/revoke/recover/recovery-code rotation + concurrency CAS, token idle/absolute expiry, security log intent/aborted/committed semantics, consent, claim-only accounts. |
| `tickets.test.ts` | Single conditional issue gate, 10-way concurrency, pack uniqueness, quota/budget/pool/frozen classification without burning, ledger failures/retry/drop, reservation TTL, start ±1ms/idempotent/replay, abandon + outbox, `/me` quota/currentTicket, supply thresholds vs in-flight, high-water/ledger projections. |
| `submission.test.ts` | Error matrix: no read/count on 401/404, malformed 1/2/3 + concurrent third single rejection row, 413 header cases, structural validation, run mismatch, semantic rejections + replay, expired/abandoned/voided, idempotency/conflict, manifest/pack integrity 503 without consume, revoked pack still accepted, incident stop, timeline ±1ms. |
| `settlement.test.ts` | API scoring against vectors, partial/wrong-answer cases, 0-QSO no aggregation, risk quarantine, R2 detail first-write failure, D1 rollback/after-commit resolution, 10-way concurrent submit, outbox pending/retry, digest conflict freeze, detail ownership/privacy/missing alert, result states. |
| `leaderboard.test.ts` | Canonical recompute 1-4 runs/top3/same-run best, tie order, eligibility filters, window assignment by endedAt, public read fields/Anonymous/pagination/invalid query, `/mine`, cache epoch invalidation, oracle rebuild/reconcile, dimension isolation. |
| `lifecycle.test.ts` | Callsign change cooldown/tombstone/continent/versions/snapshot immutability, privacy toggle, hide/unhide recovery + recompute, delete pending matrix/cancel (auth + reauth) uniform failures, security log failure semantics, purge matrix + idempotency + audit sanitization, tombstone expiry. |
| `moderation.test.ts` | Access JWT verification (iss/aud/exp/signature), dual approval same-operator rejection, review transitions + recompute/epoch/audit/log, concurrent double approve, ban/unban, admin hide, reset recovery, revoke pack, flags/unfreeze, manifest rebind positive/negative/audit, claim approval isolation + permanent eligibility exclusion, queue SLA/30-day closure, supply/sampling reports. |
| `ops.test.ts` | Reconcile readonly requirement, snapshot restore ledger/attempt/quota/budget blockers + restored settle, frozen open tickets, credential/state log replay (intent-only conservative, committed, loosening not applied), purge continuation, ledger unavailability unresolved, supply alerts/precheck-fail, scheduled outbox retry + detail expiry. |
| `ingest.test.ts` | Narrow ingest valid 6-variant batch + audit only, duplicate batch idempotency, auth/route/query/table-arg rejection, missing/duplicate pick_rank, duplicate packHash (batch + D1 + ledger history), bad signature/expired manifest, corrupt pack bytes, non-issue_new version. |

## Deployment boundary checklist (wrangler-config test)

- `name=ssb-runner-leaderboard`, `main=src/index.ts`, valid UTC `compatibility_date <= today`.
- `workers_dev=false`, `preview_urls=false`; routes `app.ssbrunner.com/api/lb/*` and nightly
  `nightly.ssbrunner.com/api/lb/*` on zone `ssbrunner.com`.
- `observability.enabled=true`, `traces.enabled=true`, `head_sampling_rate <= 0.25`.
- Stable/nightly D1 `LEADERBOARD_DB` ids and all six R2 buckets (`PACKS`, `DETAILS`,
  `LEDGER`, `SECURITY_LOG`, `SETTLEMENT_LOG`, `ARCHIVE`) are distinct.
- Required fail-closed vars present (`MANIFEST_TRUST`, `ISSUE_NEW_MANIFEST_VERSIONS`,
  `MIN_MANIFEST_VERSION`, timing/retention/consent, `HOST_MODE`, `ALLOWED_ORIGINS`,
  `ADMIN_ACCESS_*`); feature flags default OFF and `READONLY_MODE=true`.
- No secret-looking vars; fixture test key never configured.

## Manual smoke (nightly, after enabling flags)

1. Enable flags for nightly via deployment config (or dual-approved `flags`), register a
   test player, consent, issue a ticket, start, submit a valid payload, verify `200`
   verified, `GET /runs/{id}` detail and public leaderboard after 3 runs (`/mine`).
2. Ingest a 6-variant test batch via `wrangler.ingest.jsonc` with a separate `INGEST_TOKEN`.
3. Trigger scheduled maintenance and verify outbox confirmations, purge of a test deletion,
   detail expiry, and supply status report.
