# Online Leaderboard Operations (v0.5.0)

This directory holds the operational runbooks for the Cloudflare Worker backend in
`deploy/cloudflare/leaderboard/`. All procedures assume separate `stable` and `nightly`
environments (distinct D1 ids, R2 buckets, trust config and host values).

## Boundaries and secrets

- Runtime Worker bindings: `LEADERBOARD_DB` (D1), `LEADERBOARD_PACKS` (R2, read-only packs
  and manifests), `LEADERBOARD_DETAILS` (private run details), `LEADERBOARD_LEDGER`,
  `LEADERBOARD_SECURITY_LOG`, `LEADERBOARD_SETTLEMENT_LOG` (append-only external logs) and
  `LEADERBOARD_ARCHIVE` (backup/archive).
- Secrets are never placed in `wrangler.jsonc` vars. Configure with
  `wrangler secret put LB_SERVER_SECRET` (required, >= 32 chars), optional
  `TURNSTILE_SECRET` (required when `TURNSTILE_REQUIRED=true`), and for the narrow ingest
  Worker `wrangler secret put INGEST_TOKEN -c leaderboard/wrangler.ingest.jsonc`.
- Feature flags (`ENABLE_REGISTRATION`, `ENABLE_ISSUE`, `ENABLE_SUBMIT`,
  `ENABLE_PUBLIC_LEADERBOARD`, `READONLY_MODE`) default OFF / read-only in config and in
  deployed vars. Enable explicitly per channel after acceptance.
- `HOST_MODE=web` is the Web same-origin entry (`app.ssbrunner.com` /
  `nightly.ssbrunner.com`). A desktop no-credential entry returning Bearer tokens in the
  body must be deployed on a separate host that Web origins cannot read
  (`leaderboard/wrangler.desktop.jsonc` placeholder, `ALLOWED_ORIGINS` empty).
- Host mode is a deployment input; UA, headers, body fields and path prefixes never switch
  token delivery.

## Runbooks

| Topic | Document |
|---|---|
| Pool supply, budgets, thresholds and ingest | [supply-pooling.md](./supply-pooling.md) |
| D1 snapshot restore and reconciliation | [d1-restore.md](./d1-restore.md) |
| Manifest rotation and key revocation | [key-rotation.md](./key-rotation.md) |
| Moderation, review queue and dual approval | [moderation.md](./moderation.md) |
| Deletion, purge and retention | [purge-retention.md](./purge-retention.md) |
| Acceptance matrix and commands | [acceptance-matrix.md](./acceptance-matrix.md) |
| Rollout, flags and rollback | [rollout.md](./rollout.md) |

## Healthy signals

- `GET /api/lb/v1/health` returns only `{ "ok": true, "readonly": <bool> }`.
- Structured logs contain only request ID, route template, method, status, error code,
  duration and optional counts; never bodies, tokens, cookies, recovery codes, callsigns or
  object keys.
- `/api/lb/v1/admin/supply` (Cloudflare Access JWT required) reports available packs,
  remaining days, thresholds, budget partitions and alerts without secrets.

## Client build and Web registration boundary

- Web builds use same-origin relative paths (`/api/lb/v1/`) and rely on the HttpOnly
  session cookie plus the `X-LB-CSRF` double-submit header; no token is returned in
  response bodies or stored in local/session storage.
- Desktop builds must pass the two deployment host bases at build time:
  `--dart-define=LEADERBOARD_API_BASE=https://<api-host>/api/lb/v1/` and
  `--dart-define=LEADERBOARD_ENTRY_BASE=https://<desktop-entry-host>/api/lb/v1/`.
  The entry host is the separate no-credential host (`wrangler.desktop.jsonc`) and must
  not expose CORS to the Web origin. Native session tokens live in the OS secure store
  (Keychain / libsecret / DPAPI); when it is unavailable the client refuses to save and
  prompts instead of falling back to plaintext.
- `/leaderboard_register.html` is the isolated Web registration shell
  (`web/leaderboard_register.js`). Its own CSP rule in `web/_headers` allows Cloudflare
  Turnstile; the main Flutter trainer CSP must not add `challenges.cloudflare.com`. Build
  injects the public site key from `--turnstile-site-key` / `TURNSTILE_SITE_KEY`; without
  a key the page stays fail-closed and explains registration is unavailable.
