# Manifest Trust, Key Rotation and Revocation Runbook

## Read-only trust configuration

- `MANIFEST_TRUST` is JSON mapping each `manifestVersion` to exactly one
  `{ keyId, alg: "Ed25519", publicKey (raw 32-byte base64url), acceptExisting, issueNew }`.
  Duplicate versions, unknown algorithms, malformed keys or reusing a `keyId` across
  versions fail configuration validation and make the environment fail closed (503).
- `ISSUE_NEW_MANIFEST_VERSIONS` lists versions eligible for new ticket issuance. It must
  reference trusted, non-revoked `accept_existing` versions at or above
  `MIN_MANIFEST_VERSION`.
- Policy is evaluated on every request: version in the appropriate set, `>= MIN`, manifest
  not expired and `manifest.expiresAt >= ticket.expiresAt + AUDIT_WINDOW_DAYS`, and the
  version's own key binding. Only the signature result is cached, keyed by
  `(manifestVersion, canonicalDigest, keyId, signature, packHash)`; policy is never cached.
- `packHash` never contains `manifestVersion` or `poolEpoch`; rotation re-signs the same
  complete packs without rebuilding them.

## Normal rotation

1. Generate a new offline key pair for the new `manifestVersion` (never reuse a keyId or
   allow the old key to verify a new version).
2. Re-sign the new manifest over the existing pack entries with identical
   `packHash/objectKey/length/maxScore/stationContinent/variantNonce`, sorted by
   `packHash`, with `expiresAt` covering the longest ticket lifetime + audit window.
   Two-person review and publish the manifest (`manifests/v<version>.json`).
3. Deploy read-only trust config: add the new version (acceptExisting + issueNew) while
   keeping the old version in `acceptExisting`.
4. Dual-approve `rebind_manifest` `{ fromVersion, toVersion }` to atomically switch all
   `available` `seed_pool` rows to the new `manifest_version`. The action verifies that the
   new manifest covers all available entries identically; otherwise it fails and audits
   `rebind_manifest_failed` without changing rows.
5. Set `ISSUE_NEW_MANIFEST_VERSIONS` to the new version only. Verify new tickets use the new
   version and old in-flight tickets still submit (old version remains `accept_existing`).
6. Remove the old version/key from `accept_existing` and raise `MIN_MANIFEST_VERSION` only
   after all tickets issued under the old version expire and the audit window passes.

## Emergency revocation (key leak or bad manifest)

1. Freeze new issuance / enter read-only via dual-approved `flags` first.
2. Publish a new higher `manifestVersion` signed by a new unprotected key; raise
   `MIN_MANIFEST_VERSION`, set `ISSUE_NEW_MANIFEST_VERSIONS` to the new version, remove the
   compromised version from `issue_new` and then from `accept_existing`.
3. Revoke affected available packs via dual-approved `revoke_pack` (available -> revoked
   only; already-issued tickets are unaffected and still submit).
4. Handle already-issued tickets under a pre-approved runbook (re-issue, manual review, or
   announced void) with audit; never keep a leaked key trusted just for convenience.
5. Negative tests: an old key signing a new/higher version must fail; after trust config
   updates even a hot isolate must reject removed/revoked versions (verify cache never
   bypasses policy); starter/refresh configs stay fail-closed on missing/conflicting keys.
