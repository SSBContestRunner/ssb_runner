# leaderboard_core

Pure-Dart Protocol v1 core shared by the Flutter client and the offline pack
tool (`tool/leaderboard_packs`). It has no Flutter or native build-hook
dependencies.

## Contents

- `constants.dart`: Protocol v1 constants (`kProtocolVersion`,
  `kRulesetVersion`, `kGeneratorVersion`, `kContentVersion`, timing constants,
  board dimensions).
- `normalization.dart` + `nfkc_ascii_table.g.dart`: callsign and exchange
  normalization. The NFKC table is generated from
  `fixtures/leaderboard/v1/nfkc_ascii.tsv` with
  `dart run tool/generate_nfkc_table.dart`; illegal characters are never
  deleted.
- `lbc1.dart`: canonical LBC1 binary encoding and strict decoder.
- `hashes.dart` / `submission.dart`: domain-separated payload, pack and board
  hashes plus ISO week/month window keys. `canonicalPackHash` only hashes the
  fourteen Protocol §2.3 pack fields, so `poolEpoch` and `manifestVersion`
  never change `packHash`.
- `pack.dart`: immutable `RankedPack` / `PackItem` model, strict LBP1
  encode/decode (`"LBP1" || LBC1(packMap)`), object content addressing and the
  full-pack `maxScore` formula. Historical packs with duplicate truth callsigns
  stay decodable for Protocol §4 scoring; use `ensureUniqueTruthCallsigns` to
  guard newly generated packs.
- `manifest.dart`: canonical signing bytes and Ed25519 signing/verification.
- `random.dart`: frozen deterministic `LeaderboardRandom` (xoshiro128** seeded
  by SHA-256 of `lb:v1:prng|<seed>|<continent>|<nonce>|<stream>`, 16-bit limb
  multiplication so Dart VM and Web agree).
- `generator.dart`: deterministic ranked balanced generator (25% same
  continent, largest-remainder cross-continent split, 4-item micro-blocks that
  give exact 20-item blocks and ±1 checkpoint balance).
- `settlement.dart`: verified settlement with truth-callsign dedupe first,
  penalties, multipliers and bound flags.
- `timeline.dart`: Protocol §5 timeline validation returning machine codes.
- `content_latency.dart`: compact clip-based content latency manifest model and
  resolver (`ContentLatencyManifest.resolve`), so the client can compute
  `minServeMs` / `minAnswerMs` for any `(callsign, exchange)` from the JSON
  fixture at `fixtures/leaderboard/content/content_latency_v1.json` without
  decoding audio at runtime.

## Verification

```bash
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos --fatal-warnings
dart test
dart run bin/verify_vectors.dart
```

`bin/verify_vectors.dart` prints PASS/FAIL per category against
`fixtures/leaderboard/v1/vectors.json` and exits non-zero on failure.

## Content latency JSON for the client

The Flutter app should declare
`fixtures/leaderboard/content/content_latency_v1.json` as an asset and parse
it with `ContentLatencyManifest.fromJson`. The resolver is pure Dart and does
not use `dart:io`, so it runs on Web and desktop with identical results.
