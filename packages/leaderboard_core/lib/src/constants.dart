/// Protocol v1 constants shared by the client, the offline pack tool and the
/// golden vectors in `fixtures/leaderboard/v1/vectors.json`.
const int kProtocolVersion = 1;

/// Scoring/validation rule version embedded in packs and tickets.
const int kRulesetVersion = 1;

/// Generator profile version (PRNG + ranked continent-balance profile).
const int kGeneratorVersion = 1;

/// Content version bound to the offline latency manifest.
const String kContentVersion = '2026-12-15.v1';

/// Seed pool version used by the first board dimensions.
const int kSeedPoolVersion = 1;

/// Consent text version accepted by the leaderboard upload flow.
const String kConsentVersion = '2026-12-15';

const int kStartGraceMs = 60000;
const int kSubmitGraceMs = 30000;
const int kClockToleranceMs = 5000;
const int kDurationSeconds = 1800;
const int kDurationMs = kDurationSeconds * 1000;
const int kMalformedAttemptLimit = 3;
const int kPayloadMaxBytes = 262144;
const int kRawFieldMaxChars = 16;

/// `expiresAt = issuedAt + start grace + duration + submit grace`.
const int kExpiresAfterIssueMs = kStartGraceMs + kDurationMs + kSubmitGraceMs;

/// Latest legal timestamp of the first served event.
const int kFirstServedMaxMs = kStartGraceMs + kClockToleranceMs;

/// Payload schema version included in `payload_sha256`.
const int kPayloadSchemaVersion = 1;

/// Pack format tag written into every full pack map.
const String kPackFormat = 'lb.pack.v1';

/// Binary pack magic prefix (`LBP1`).
const String kPackMagic = 'LBP1';

/// Fixed contest/mode/difficulty identifiers of Protocol v1.
const String kContestId = 'CQ-WPX';
const String kModeId = 'run';
const String kDifficultyId = 'standard';

/// Exact keys of the full pack map that participate in `packHash`.
///
/// `poolEpoch` and `manifestVersion` are deliberately absent.
const List<String> kPackMapFields = <String>[
  'packFormat',
  'contestId',
  'modeId',
  'difficultyId',
  'durationSeconds',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
  'stationContinent',
  'variantNonce',
  'packLength',
  'maxScore',
  'items',
];

/// Board dimensions that form `boardKey` (exactly eight fields).
const List<String> kSupportedBoardDimensions = <String>[
  'contestId',
  'modeId',
  'difficultyId',
  'durationBucket',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
];

/// The six contest station continents.
const List<String> kContinentCodes = <String>[
  'AF',
  'AS',
  'EU',
  'NA',
  'OC',
  'SA',
];

/// Default ranked pack length
/// (512 = 128 same-continent + 384 cross-continent).
const int kDefaultPackLength = 512;

/// Every ranked pack length must be a multiple of four so the 25%
/// same-continent quota and the 4-item micro-block layout stay exact.
const int kPackLengthStep = 4;

/// Maximum legal `minServeMs` / `minAnswerMs` value in a pack item.
const int kMaxLatencyMs = 600000;
