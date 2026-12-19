# ssb_leaderboard_packs

Offline pure-Dart tooling for the v0.5.0 leaderboard:

- builds the compact clip-based content latency manifest from
  `assets/voice/**` MP3 bytes (MPEG frame headers only, no audio decoding);
- mirrors the app's WPX prefix extraction and DXCC lookup to index
  `assets/callsign/callsigns.txt` into a per-continent pool;
- generates deterministic 6-continent candidate packs, filters them against the
  global absolute quality bandwidth and produces a batch report with separate
  `measured` and `simulated` sections;
- signs, verifies and rotates Ed25519 manifests with a read-only trust config;
- builds `seed_pool` dry-run rows with unique CSPRNG `pick_rank` values and
  validates them before the narrow ingest endpoint.

It never writes production D1/R2, never embeds production keys and never opens
leaderboard endpoints.

## Commands (run from `tool/leaderboard_packs`)

```bash
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos --fatal-warnings
dart test

# Regenerate the committed compact latency manifest from voice assets.
dart run bin/build_content_latency_manifest.dart

# Produce a nightly-style batch without touching production storage.
dart run bin/generate_batch.dart \
  --out /tmp/lb_batch \
  --pack-length 512 \
  --pool-epoch 1 \
  --target-per-continent 1 \
  --max-candidates-per-continent 48 \
  --trials 4

# Sign an unsigned manifest with the test key (test/CI only, or an offline
# production key file in the protected signing environment).
dart run bin/sign_manifest.dart \
  --manifest /tmp/lb_batch/manifest.unsigned.json \
  --key ../../fixtures/leaderboard/v1/test_signing_key.json \
  --out /tmp/lb_batch/manifest.signed.json

# Verify a signed manifest against a trust config (fail-closed loader).
dart run bin/verify_manifest.dart \
  --manifest ../../fixtures/leaderboard/v1/manifest.test.json \
  --trust ../../fixtures/leaderboard/v1/trust.test.json

# Rotate an existing packHash set into a new manifestVersion without
# rebuilding any pack.
dart run bin/rotate_manifest.dart \
  --manifest ../../fixtures/leaderboard/v1/manifest.test.json \
  --key <new-key.json> \
  --manifest-version 2 --min-manifest-version 2 \
  --issued-at 1767225600000 --expires-at 1790000000000 \
  --out /tmp/manifest-v2.json
```

## Content latency manifest

Generated file:
`fixtures/leaderboard/content/content_latency_v1.json` (outside the frozen
`fixtures/leaderboard/v1/` vectors). Both this tool and the Flutter client read
that same file.

- `segments` maps each spoken token (`A`-`Z`, `0`-`9`, `/` -> `PORTABLE`) to
  the infimum clip duration in integer milliseconds across all allowed accents
  (`CN`, `Global`, `IN`, `JP`, `RU`, `UK`, `US`), phonic modes and the maximum
  allowed playback speed `1.3` (the app currently exposes no playback-speed
  setting, so `[1.0, 1.3]` is the documented allowed set).
- `formula`: `minAnswerMs = callsignAudioMs + exchangeAudioMs + 1600`,
  `minServeMs = callsignAudioMs + exchangeAudioMs + 2000`, with CQ-WPX
  exchanges spoken with three-digit audio width (zero padded). Since
  `serveFloorMs > answerFloorMs`, `0 <= minAnswerMs < minServeMs` always holds.
- `sourceAssets` records the overall and per-accent SHA-256 digests of the 658
  MP3 clips used.
- `ContentLatencyManifest.resolve` in `leaderboard_core` is the shared resolver
  for offline generation, tests and the Flutter precheck.

## Trust, rotation and revocation semantics

- `TrustConfig` binds every `manifestVersion` uniquely to one `keyId` + `alg` +
  public key and/or canonical manifest digest. Duplicate version keys are
  rejected by the strict JSON loader.
- `acceptExisting` and `issueNew` are evaluated separately. Revoking a version
  removes it from new issuance only; already issued tickets keep verifying
  until expiry/audit window. Retiring a version disables both sets. Raising
  `minManifestVersion` is monotonic; lowering is rejected.
- Pack revocation is separate: `revoked` only removes rows from the new-issue
  `seed_pool` set; existing tickets still settle against their ticket pack.
- `loadTrustConfigFailClosed` returns a deny-all config on any read, parse or
  validation error, so a broken trust file can never accept a manifest.
- Rotation re-signs the existing entries into a strictly higher
  `manifestVersion`; `packHash` and object keys are unchanged.

## Reports

`generate_batch.dart` writes:

- `report.json`: `inputs`, `measured` (quality bandwidth/baseline, accepted and
  rejected variants, rejection reason counts, unsigned manifest, seed-pool
  dry-run rows and validation) and `simulated` (model version, tiers, trials,
  fairness P95 deviations, confidence intervals, pick-package strategy
  comparison, best-of-three opportunity spread). Simulated values are always
  under the `simulated` section; nothing estimated is presented as measured.
- `packs/<packHash>.lbp1`, `pack_hashes.txt`, `manifest.unsigned.json`,
  `seed_pool_dry_run.json` and `seed_plan.json`.
- Pass the recorded `seed_plan.json` with `--seed-plan` to replay the same
  batch bit-for-bit (same inputs required).
