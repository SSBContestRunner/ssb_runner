# D1 Snapshot Restore Runbook (Security Event)

D1 Time Travel/restore rolls back `seed_pool.status`, tickets, quota counters, runs, boards
and audit rows. The external append-only logs (issue ledger, security/lifecycle log,
settlement log) live outside the D1 boundary and are the source of truth for what happened
after the snapshot.

## Procedure

1. **Freeze** read-only (dual-approved admin action `flags: { readonlyMode: true }`). Stop
   background writers and deploy/rollout jobs. Do not open new issuance.
2. **Restore** the target snapshot into the environment. Keep the old environment isolated.
3. **Reconcile**:

   ```sh
   curl -sS -X POST "https://<host>/api/lb/v1/admin/reconcile" \
     -H "Cf-Access-Jwt-Assertion: $ACCESS_JWT"
   ```

   `reconcileAfterRestore` requires `readonly_mode=true` and otherwise returns `409`.
   It performs:
   - Issue ledger replay: rebuilds `ledger_issued_packs` (all ledger `packHash` values are
     blocked permanently, even if `seed_pool` rows are missing/re-imported),
     `seed_pool.status='issued'` for available rows, `ledger_issued_attempts`,
     `player_quota_high_water`, and `daily_budget_high_water` (global + partitions).
   - Security/lifecycle log replay: discards `intent+aborted`; applies committed events; for
     intent-only events, invalidates credentials (token/recovery) and applies tightening
     states (delete/hide/ban/tombstone/eligibility/reject), while ignoring intent-only
     loosening states (cancel/unban/unhide/tombstone removal/approve). Read-only is never
     relaxed by old events.
   - Freezes all `open` (including unconfirmed) snapshot tickets to `frozen`; they cannot be
     confirmed, started, submitted or shown as `currentTicket`.
   - Settlement log replay: decrypts and verifies digests, restores accepted/semantic
     rejected runs, malformed rejection rows and abandon/consume states idempotently without
     re-scoring or creating new authorization. Conflicts or unreadable summaries are
     reported in `unresolved`.
   - Verifies trust config, manifest signatures and pack content hashes.
   - Rebuilds `player_board_scores` from `runs` and advances `cache_epoch`.
   - Writes sanitized `admin_audit` (`reconcile_after_restore`).
4. **Review the report**: `{ issuedPacksBlocked, attemptsRestored, quotaHighWater,
   budgetHighWater, frozenTickets, replayedOutcomes, unresolved[], boardsRebuilt }`.
   Any `unresolved` entry keeps the environment read-only and requires manual review.
   Evidence: verify a previously issued `packHash` cannot be issued again, reused
   `issueAttemptId` cannot burn a new pack, quota/budget high water did not drop, old tokens
   / recovery codes from the snapshot fail, deleted/hidden/banned accounts did not
   resurrect, and trust/manifest verification passed.
5. **Unfreeze** only with a fresh dual approval (`approvals` action `unfreeze`, two distinct
   operators). Unfreeze in stages (public read, old accounts, new accounts) per incident
   policy.

## Frozen ticket handling

- Frozen tickets are never revived by retry/confirmation. They remain visible for status
  queries.
- Only after two-person confirmation that no settlement exists may a frozen ticket be
  voided manually with audit.

## Backups

- Keep D1 Time Travel for short-term mistakes; export periodic private backups to
  `LEADERBOARD_ARCHIVE` (daily 7, weekly 4, monthly 3). Signed manifests, public keys and
  version->key bindings are archived with packs; private keys never enter R2/CI.
- Re-run manifest/pack verification after any restore; failures keep writes disabled.
