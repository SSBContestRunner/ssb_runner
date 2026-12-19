# Moderation, Review Queue and Dual Approval Runbook

## Admin authentication and approvals

- All `/api/lb/v1/admin/*` endpoints require a Cloudflare Access JWT in
  `Cf-Access-Jwt-Assertion`, verified with the configured Ed25519 public key, `iss`, `aud`
  and `exp`. Missing/invalid/expired JWTs and ordinary player tokens are rejected (401).
- High-impact actions are executed only through dual approval:
  1. Operator A calls `POST /api/lb/v1/admin/approvals` with `{ action, target, params, reason }`.
  2. A different operator B calls `POST /api/lb/v1/admin/approvals/{id}/approve` within 24h.
  - Same operator approval returns `403 approval_forbidden`; repeated/expired approvals
    return `409/410`. Execution failures mark the approval `failed` and are audited.
- Actions: `review`, `ban`, `unban`, `hide`, `unhide`, `revoke_pack`, `reset_recovery`,
  `claim_decision`, `rebind_manifest`, `reconcile`, `purge`, `flags`, `unfreeze`,
  `close_unresolved` (also available through explicit admin endpoints/reports).
- Every action writes `admin_audit` (actor, action, target, sanitized before/after, reason,
  request ID, timestamp) and never stores tokens, recovery codes, hashes or secrets.

## Quarantine review

- `GET /api/lb/v1/admin/quarantine` lists quarantined runs ordered by risk score desc,
  quarantine time asc, with computed `firstReviewDueAt` (+7 days) and `closeUnresolvedAt`
  (+30 days) and overdue flags. Queue saturation never auto-rejects or auto-promotes.
- Review actions via dual-approved `review`:
  - `approve`: `quarantined -> verified`; same batch recomputes materialized boards and
    advances cache epoch; if the player is hidden/banned or has 0 QSOs the status becomes
    verified but materialization filters still exclude it.
  - `reject`: `quarantined -> rejected`, sets current `review_reason`, keeps first
    `reject_reason`, never enters boards, does not re-consume quota or alter the ticket.
  - `keep`: stays quarantined with note.
  - `close_unresolved`: stays quarantined, moves out of the default work queue.
- Scheduled maintenance closes runs still without a conclusion 30 days after quarantine
  (`review_action=closed_unresolved`), never promoting them.
- Run `closeUnresolvedQuarantine`/action `close_unresolved` and verify audit trail.

## Account and visibility actions

- `ban` / `unban`: flips `players.status` active<->banned, recomputes all player boards and
  cache epoch in the same batch; banning never returns quota.
- `hide` / `unhide`: admin visibility write shared with user hide/unhide, records
  `hidden_by=admin`, recomputes boards and advances epoch.
- `reset_recovery`: increments `token_version`, invalidates old tokens, replaces the
  recovery hash, returns the new 16-character code once via the control channel; audit
  never contains the code. Never reset an account based only on callsign/license/screenshot.
- `claim_decision`: approve transfers only the callsign binding after rechecking status,
  binding versions and open tickets for both parties; old holder's disputed runs are
  permanently `leaderboard_eligible=0`; accounts, credentials, tickets, scores and details
  remain isolated. Reject leaves everything unchanged.
- `revoke_pack`: only `available -> revoked`; issued tickets continue to satisfy
  submission without consulting `seed_pool.status`.

## Top-10 sampling

- `GET /api/lb/v1/admin/sampling?day=YYYY-MM-DD` returns the daily UTC top-10 sample across
  all / current week / current month, deduplicated by runId with coverage ratios. Routine
  sampling never changes verdicts; evidence-based concerns go through dual-approved review
  plus optional admin hide.
