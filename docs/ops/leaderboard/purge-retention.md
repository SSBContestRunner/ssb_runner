# Deletion, Purge and Retention Runbook

## Deletion lifecycle

1. `DELETE /api/lb/v1/me` requires session + current recovery code. It sets
   `status=pending_deletion`, `delete_requested_at=now`, `purge_after=now+7d`, immediately
   removes all materialized board rows/visibility (cache epoch advanced) and writes audit +
   security log. Pending accounts may only use `GET /me` and cancel; other endpoints return
   `403 account_pending_deletion`.
2. `POST /api/lb/v1/me/delete/cancel` accepts either:
   - current session + recovery code, or
   - unauthenticated `{ playerId, recoveryCode }` (cancel-only, no token/cookie issued;
     uniform `403 invalid_credentials` for wrong code/nonexistent/expired-pending).
   Cancellation restores `active`, clears delete timestamps, recomputes boards and advances
   cache epoch (scores still subject to eligibility).
3. After `purge_after`, the scheduled job (or dual-approved `purge`) executes the deletion
   matrix idempotently and per-player (failures retry on the next run).

## Purge matrix (per player)

| Store | Action |
|---|---|
| `players` | Delete identity and credential hashes (tombstone created first). |
| `deleted_callsigns` | Insert `HMAC(secret, name_norm)` with source `delete`, `purge_after=now+90d`; expired tombstones removed by job. No plaintext callsign stored. |
| `tickets` | Delete ticket rows/player link (pack stays `issued`; ledger projection retains `packHash`). |
| `runs` | Delete runs incl. rejected audit rows. |
| `submission_rejections` | Delete rows tied to the player's tickets/runs. |
| `player_board_scores` | Delete all materialized rows; cache epoch advanced. |
| `player_quota_high_water` | Delete player rows. |
| `ledger_issued_attempts` | Delete player's attempt projection; `ledger_issued_packs` retained permanently. |
| `callsign_claims` | Delete claim rows with evidence references. |
| `admin_audit` | Redact `stationCallsign` / `displayName` / callsign values in before/after JSON; keep non-PII skeleton + purge audit. |
| `settlement_outbox` | Delete player-related rows (external settlement log is append-only and retained). |
| R2 details | Delete private detail objects for the player's runs before D1 deletion; R2 failure keeps player pending for retry. |
| External logs | Append-only retained; never contain plaintext callsign/token/recovery code. |

## Retention

- Run details: `DETAILS_RETENTION_DAYS` (90) from submission; after expiry the object is
  deleted and `detail_key` cleared; reads return `410 detail_expired` (or unavailable if
  unexpectedly missing -> `503 detail_unavailable` + integrity incident).
- Rate counters: 48 hours (TTL + scheduled prune).
- Tombstones: 90 days.
- Settlement outbox confirmations: at least 90 days; pending (unconfirmed) outbox rows are
  never deleted by cleanup and are retried by scheduled maintenance.
- Backups: daily 7 / weekly 4 / monthly 3 per incident policy; privacy notice must document
  backup retention.

## Verification

- After purge: all D1 rows for the player gone, R2 detail objects gone, tombstone exists,
  audit JSON redacted, `ledger_issued_packs` and external logs intact, pack never returns to
  `available`, repeated job run adds no side effects (no duplicate purge audit/events).
- Test re-registration with the same callsign is blocked until the tombstone expires.
