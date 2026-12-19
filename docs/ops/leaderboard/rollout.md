# Rollout, Feature Flags and Rollback (v0.5.0 Leaderboard)

## Default state

All feature flags ship OFF / read-only in `deploy/cloudflare/leaderboard/wrangler.jsonc`
and in the nightly environment:

- `ENABLE_REGISTRATION=false`
- `ENABLE_ISSUE=false`
- `ENABLE_SUBMIT=false`
- `ENABLE_PUBLIC_LEADERBOARD=false`
- `READONLY_MODE=true`

Stable (`app.ssbrunner.com`) and nightly (`nightly.ssbrunner.com`) use separate D1
databases, separate R2 buckets for packs/details/ledger/security/settlement/archive,
separate manifest trust config and separate host configuration. Never share a D1
database, R2 bucket, trust config or signing key between them.

## Production preconditions (all required before Stage 1)

1. Offline signing ceremony completed with production Ed25519 keys: the private key stays
   offline; only the version-bound public key is configured in `MANIFEST_TRUST` with
   `ISSUE_NEW_MANIFEST_VERSIONS` containing the new manifest version. The test key in
   `fixtures/leaderboard/v1/test_signing_key.json` must never appear in any deployment.
2. At least 15 days of signed, bandwidth-filtered packs are ingested through the narrow
   ingest Worker (separate credential, only `seed-pool/batches` accepted); supply report
   is green for every continent used by tickets.
3. Separate desktop no-credential entry host is deployed (`wrangler.desktop.jsonc`
   placeholder filled with its own domain/cert, `HOST_MODE=desktop`, no CORS). Web uses
   the same-origin Web host (`HOST_MODE=web`) with HttpOnly cookie + CSRF.
4. Cloudflare Access application and operator identities are configured; admin JWT
   verification vars (`ADMIN_ACCESS_*`) are set and dual approval has been tested with
   two operators.
5. External append-only logs (ledger, security/lifecycle, settlement) are configured in
   separate R2 buckets with retention/object-lock policy; restore drill in
   [d1-restore.md](./d1-restore.md) has been run once with a snapshot clone.
6. Turnstile site key/secret are configured for the Web deployment
   (`TURNSTILE_REQUIRED=true` for Web; desktop relies on PoW). The isolated
   `/leaderboard_register.html` shell is reachable under its own CSP and the main
   Flutter trainer CSP does not allow `challenges.cloudflare.com`. The main trainer CSP
   (with build-generated inline-script hashes) and Service Worker update alignment are
   verified in staging before enabling Web registration.
7. Consent copy, privacy policy, recovery/delete retention copy and the "verified is not
   proof of live operation" honesty copy are published and match `CONSENT_VERSION`.
8. Client release builds pass `LEADERBOARD_API_BASE` and `LEADERBOARD_ENTRY_BASE`
   (`--dart-define`) for desktop; a build without them fails closed when the leaderboard
   entry is opened.

## Rollout sequence

1. **Nightly internal (flags ON in nightly only)**: run the smoke flow in
   [acceptance-matrix.md](./acceptance-matrix.md) with a test account: register/consent →
   issue → start → submit → verified result → 3 runs → public leaderboard + `/mine`;
   ingest a 6-variant test batch; trigger scheduled maintenance; verify outbox and purge.
2. **Stable read-only**: public leaderboard read and `/me` / quota view only;
   `ENABLE_ISSUE=false`, `READONLY_MODE=true`. Confirms routing, TLS, headers and latency
   without consuming supply.
3. **Stable registration + issue (bounded cohort)**: enable `ENABLE_REGISTRATION` and
   `ENABLE_ISSUE` only within the configured daily budget; keep `ENABLE_SUBMIT=true` and
   watch supply report, 429 rates, issue ledger confirmation rate, quarantine rate and
   precheck-fail alarms for at least one full daily cycle. `precheck_fail` only alarms; it
   never auto-disables issuance.
4. **Full stable**: enable `ENABLE_SUBMIT` and `ENABLE_PUBLIC_LEADERBOARD` with normal
   quotas. Quarantine queue SLA: first review within 7 days, unresolved closure after 30
   days. Never promote quarantined runs automatically.
5. **Ramp flags** are read-only deployment/flag changes; never mutate quota/trust config
   per request. Each flag change is recorded in `admin_audit` (or deployment record) and
   bumps the cache epoch when visibility materialization is affected.

## Rollback / incident procedures

- **Stop new issuance only**: set `ENABLE_ISSUE=false` (or let supply thresholds block
  new tickets). Already issued unexpired tickets keep their `start`/submit rights; their
  results remain valid.
- **Stop all new submissions (incident)**: use the dual-approved `flags` action to enter
  incident mode. Before-write submissions return `503 not_committed`; in-flight write
  outcomes are resolved by querying `GET /runs/{runId}/result` per the error matrix.
- **Public leaderboard read-only**: set `ENABLE_PUBLIC_LEADERBOARD=false` or
  `READONLY_MODE=true`; the board is served from materialized rows and requires no write
  path.
- **Bad manifest / key compromise**: remove the version from `ISSUE_NEW_MANIFEST_VERSIONS`
  and mark it retired in `MANIFEST_TRUST`; rotate to a new manifest version signed with a
  new key ([key-rotation.md](./key-rotation.md)). Already issued tickets covered by an
  accepted existing version are not invalidated unless the version is retired explicitly.
- **Bad pack identified**: revoke the pack through dual-approved moderation; already
  issued tickets keep their existing result; new issuance no longer selects the pack.
  Freeze settlement for suspected server-integrity anomalies (`not_committed`, score
  upper-bound violation) and investigate before unfreezing.
- **D1 corruption / bad deploy**: freeze writes, restore from snapshot and run
  `reconcileAfterRestore` ([d1-restore.md](./d1-restore.md)); stay read-only until every
  unresolved item is cleared and unfreeze through dual approval.
- **Client regression**: the client entry is additive behind the topbar icon; a bad
  client build can be rolled back independently because the backend protocol is
  versioned (`rulesetVersion`, `generatorVersion`, `contentVersion`, `seedPoolVersion`).
  Do not change pack/content versions in place; publish a new version and manifest.

## Evidence to record per rollout step

- Deployment identifier/commit, flag values, trust config digest and manifest version.
- Supply/budget report snapshot, daily quota/budget counters, ledger confirmation status.
- Smoke-flow result IDs and public board screenshot/JSON after 3 runs.
- Quarantine queue age distribution and any admin approvals executed.
- Restore/rollback drill record if any incident procedure was exercised.
