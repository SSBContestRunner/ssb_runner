# Supply, Budget and Pooling Runbook

## Metrics and thresholds

`computeSupplyStatus` (exposed at `GET /api/lb/v1/admin/supply`, admin JWT required)
computes per-continent and global:

- `remainingDays = available / max(7-day average consumption, 1)`; with no 7-day history
  the conservative `SUPPLY_DEFAULT_DAILY_CONSUMPTION` (default 1) is used.
- Global thresholds: `< 60` prepare pool, `< 45` alert, `< 15` stop new accounts,
  `< 7` old accounts only, `< 3` stop new tickets / read-only degradation. Thresholds only
  restrict **new issuance** eligibility; issued, unexpired tickets keep working (`start`,
  submissions and results are unaffected unless an explicit incident flag is set).
- Daily budget: `min(DAU * 3, floor(available / AVAILABLE_RESERVE_DIVISOR))` partitioned by
  new/old/whitelist cohort. `BUDGET_PARTITION_CAPS` is read-only config.
- `precheck_fail` counts are recorded as alerts only and never trigger automatic circuit
  breaking.

## Refill procedure

1. Run the offline Dart pack generator (`tool/leaderboard_packs/`) with fixed SDK,
   content/generator/ruleset/seed-pool versions and a monotonic `poolEpoch`. Generate the
   full 6-continent variant set per seed and review the quality report.
2. Two-person review and offline signing of the manifest (`manifests/v<version>.json`,
   Ed25519, entries sorted by `packHash`). Private keys never enter CI, R2, D1 or the
   Worker.
3. Upload pack bytes content-addressed (`packs/sha256/<sha256>`) to the packs R2 bucket,
   then upload the manifest JSON.
4. Deploy/update the read-only trust config (`MANIFEST_TRUST`,
   `ISSUE_NEW_MANIFEST_VERSIONS`, `MIN_MANIFEST_VERSION`) for the target environment.
   Never put the fixture test key in deployment vars.
5. Submit the batch through the narrow ingest Worker:

   ```sh
   curl -sS -X POST "https://app.ssbrunner.com/api/lb/ingest/v1/seed-pool/batches" \
     -H "Authorization: Bearer $INGEST_TOKEN" \
     -H "content-type: application/json" \
     --data @batch.json
   ```

   The batch must contain exactly 6 variants (AF/AS/EU/NA/OC/SA) sharing one seed, with all
   manifest entries matching the uploaded pack bytes, unique `packHash` (including D1
   history and `ledger_issued_packs`) and unique `pickRank`. A replayed `batchId` returns
   `200 duplicate` with no extra writes. Only `seed_pool` and `seed_pool_batches` are
   written; any other route/table/query parameter is rejected.
6. Verify pipeline: `/api/lb/v1/admin/supply` shows updated `available` and
   `poolEpoch`/manifest counts; sample issue a ticket and check continent/variant.
   Evidence to record: manifest digest, keyId, per-continent counts, reviewers, batchId.

## Manifest rotation / rebind

Before switching `ISSUE_NEW_MANIFEST_VERSIONS` to a new manifest version, rebind available
`seed_pool` rows atomically via the dual-approved admin action `rebind_manifest`
(`{ fromVersion, toVersion }`). The action fails and audits `rebind_manifest_failed` if the
new manifest does not cover every available `packHash` with identical
`objectKey/length/maxScore/stationContinent/variantNonce`. Already-issued tickets keep
their original manifest version as long as it remains in `accept_existing`.

## Incident switches

- `readonly_mode` (dual-approved `flags`): blocks new registrations, issuance, submissions
  and public writes; `unfreeze` clears it.
- `incident_stop_submit` (dual-approved `flags`): explicitly stops in-flight submission
  acceptance with `503 not_committed` before any write; in-flight writes are reconciled per
  the D1 restore runbook.
- Never attempt to stop submissions with supply thresholds: thresholds only affect new
  issuance.
