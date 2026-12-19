import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_pool_builder.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_verified_preview.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/dxcc/prefix_row.dart';

const String _nonce = '00112233445566778899aabbccddeeff';
const String _station = 'AS';

List<PoolEntry> _pool() => const [
  PoolEntry(callsign: 'K1AAA', prefix: 'K1', continent: 'NA'),
  PoolEntry(callsign: 'W2BBB', prefix: 'W2', continent: 'NA'),
  PoolEntry(callsign: 'JA1AAA', prefix: 'JA1', continent: 'AS'),
  PoolEntry(callsign: 'JH2BBB', prefix: 'JH2', continent: 'AS'),
  PoolEntry(callsign: 'DL1AAA', prefix: 'DL1', continent: 'EU'),
  PoolEntry(callsign: 'G2BBB', prefix: 'G2', continent: 'EU'),
  PoolEntry(callsign: 'VK1AAA', prefix: 'VK1', continent: 'OC'),
  PoolEntry(callsign: 'ZL2BBB', prefix: 'ZL2', continent: 'OC'),
  PoolEntry(callsign: 'PY1AAA', prefix: 'PY1', continent: 'SA'),
  PoolEntry(callsign: 'LU2BBB', prefix: 'LU2', continent: 'SA'),
  PoolEntry(callsign: 'ZS1AAA', prefix: 'ZS1', continent: 'AF'),
  PoolEntry(callsign: '5N2BBB', prefix: '5N2', continent: 'AF'),
];

ContentLatencyManifest _manifest({String contentVersion = kContentVersion}) {
  final segments = <String, int>{
    for (final token in kContentLatencySegments.split('')) token: 120,
  };
  return ContentLatencyManifest(
    contentVersion: contentVersion,
    allowedAccents: const ['US'],
    allowedSpeeds: const [1],
    maxSpeed: 1,
    sourceAssets: const ContentSourceAssets(
      digest:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      fileCount: 1,
      byAccent: {
        'US':
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      },
    ),
    segments: segments,
    formula: const ContentLatencyFormula(
      answerFloorMs: 100,
      serveFloorMs: 500,
      exchangeAudioWidths: {kContestId: 3},
    ),
  );
}

RankedPack _referencePack({
  List<PoolEntry>? pool,
  ContentLatencyManifest? manifest,
  int packLength = 4,
}) => generateRankedPack(
  pool: pool ?? _pool(),
  latencyResolver: contentLatencyResolver(manifest ?? _manifest()),
  questionSeed: 424242,
  stationContinent: _station,
  variantNonce: _nonce,
  packLength: packLength,
);

Map<String, Object?> _ticketJson(
  RankedPack pack, {
  Map<String, Object?> overrides = const {},
}) => <String, Object?>{
  'ticketId': 'tkt_0123456789abcdef0123456789abcdef',
  'runId': 'run_0123456789abcdef0123456789abcdef',
  'contestId': pack.contestId,
  'modeId': pack.modeId,
  'difficultyId': pack.difficultyId,
  'accentId': 'auto',
  'durationSeconds': pack.durationSeconds,
  'stationCallsign': 'BI1QJQ',
  'stationContinent': pack.stationContinent,
  'questionSeed': 424242,
  'audioSeed': 424243,
  'variantNonce': pack.variantNonce,
  'packHash': pack.packHash,
  'packLength': pack.packLength,
  'maxScore': pack.maxScore,
  'manifestVersion': 1,
  'rulesetVersion': pack.rulesetVersion,
  'generatorVersion': pack.generatorVersion,
  'contentVersion': pack.contentVersion,
  'seedPoolVersion': pack.seedPoolVersion,
  'startGraceSeconds': 60,
  'submitGraceSeconds': 30,
  'issuedAt': 1767225600000,
  'expiresAt': 1767227490000,
  ...overrides,
};

void main() {
  test('a matching ticket prechecks successfully and returns the pack', () {
    final pack = _referencePack();
    final result = RankedPrecheck(
      pool: _pool(),
      latency: _manifest(),
    ).check(RankedTicket.fromJson(_ticketJson(pack)));

    expect(result.isSuccess, isTrue);
    expect(result.failure, isNull);
    expect(result.pack?.packHash, pack.packHash);
    expect(result.pack?.items, hasLength(4));
    expect(result.pack?.items.map((item) => item.ordinal), [0, 1, 2, 3]);
  });

  test('precheck is deterministic across repeated calls', () {
    final pack = _referencePack();
    final precheck = RankedPrecheck(pool: _pool(), latency: _manifest());
    final first = precheck.check(RankedTicket.fromJson(_ticketJson(pack)));
    final second = precheck.check(RankedTicket.fromJson(_ticketJson(pack)));

    expect(first.pack?.packHash, second.pack?.packHash);
    expect(first.pack?.maxScore, second.pack?.maxScore);
  });

  test('unsupported ticket configuration fails before generation', () {
    final pack = _referencePack();
    for (final override in <Map<String, Object?>>[
      {'contestId': 'CQ-WW-SSB'},
      {'modeId': 'pileup'},
      {'difficultyId': 'advanced'},
      {'durationSeconds': 600},
      {'accentId': 'us'},
      {'startGraceSeconds': 30},
      {'submitGraceSeconds': 60},
      {'rulesetVersion': 2},
      {'generatorVersion': 2},
      {'contentVersion': 'other'},
      {'seedPoolVersion': 2},
    ]) {
      final result = RankedPrecheck(
        pool: _pool(),
        latency: _manifest(),
      ).check(RankedTicket.fromJson(_ticketJson(pack, overrides: override)));

      expect(
        result.failure,
        RankedPrecheckFailure.unsupportedConfiguration,
        reason: '$override',
      );
      expect(result.isSuccess, isFalse);
    }
  });

  test('a mismatched latency manifest version is rejected', () {
    final pack = _referencePack();
    final result = RankedPrecheck(
      pool: _pool(),
      latency: _manifest(contentVersion: '2025-01-01.v1'),
    ).check(RankedTicket.fromJson(_ticketJson(pack)));

    expect(result.failure, RankedPrecheckFailure.latencyVersionMismatch);
    expect(result.detail, 'content_latency_version');
    expect(result.pack, isNull);
  });

  test('malformed ticket shapes are rejected before generation', () {
    final pack = _referencePack();
    for (final override in <Map<String, Object?>>[
      {'variantNonce': 'xyz'},
      {'packHash': 'abc'},
      {'packLength': 6},
      {'packLength': 0},
      {'stationContinent': 'XX'},
      {'maxScore': 0},
    ]) {
      final result = RankedPrecheck(
        pool: _pool(),
        latency: _manifest(),
      ).check(RankedTicket.fromJson(_ticketJson(pack, overrides: override)));

      expect(
        result.failure,
        RankedPrecheckFailure.invalidTicket,
        reason: '$override',
      );
      expect(result.detail, 'ticket_shape');
    }
  });

  test('a too small continent pool fails generation with its code', () {
    final pack = _referencePack();
    final smallPool = [
      for (final entry in _pool())
        if (entry.continent != _station) entry,
    ];
    final result = RankedPrecheck(
      pool: smallPool,
      latency: _manifest(),
    ).check(RankedTicket.fromJson(_ticketJson(pack)));

    expect(result.failure, RankedPrecheckFailure.generationFailed);
    expect(result.detail, 'pool_too_small');
    expect(result.isSuccess, isFalse);
  });

  test('a changed maxScore or packHash is reported specifically', () {
    final pack = _referencePack();
    final maxScore = RankedPrecheck(pool: _pool(), latency: _manifest()).check(
      RankedTicket.fromJson(
        _ticketJson(pack, overrides: {'maxScore': pack.maxScore + 1}),
      ),
    );
    final hash = RankedPrecheck(pool: _pool(), latency: _manifest()).check(
      RankedTicket.fromJson(
        _ticketJson(
          pack,
          overrides: {
            'packHash': '0000000000000000000000000000000000000000000000000000000000000000',
          },
        ),
      ),
    );

    expect(maxScore.failure, RankedPrecheckFailure.maxScoreMismatch);
    expect(maxScore.detail, 'maxScore');
    expect(hash.failure, RankedPrecheckFailure.packHashMismatch);
    expect(hash.detail, 'packHash');
  });

  test('pool builder filters unresolvable and duplicate callsigns', () {
    expect(
      RankedPoolBuilder(
        continentOf: (_) => '',
        prefixOf: (_) => '',
      ).build(const ['K1ABC']),
      isEmpty,
    );
    final builder = RankedPoolBuilder(
      continentOf: (call) => call.startsWith('K') ? 'NA' : 'AS',
      prefixOf: (call) => call.startsWith('K') ? 'K1' : 'bad prefix',
    );

    final entries = builder.build(const ['K1ABC', 'k1abc', 'JA1XYZ', 'K!']);

    expect(entries.map((entry) => entry.callsign), ['K1ABC']);
    expect(entries.single.continent, 'NA');
    expect(entries.single.prefix, 'K1');
  });

  test('pool builder factory reads DXCC continent and WPX prefix', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final dxcc = DxccManager(database: database)
      ..reload(const [
        PrefixRow(
          call: 'K1',
          dxccId: 291,
          continent: 'NA',
          zones: (cqz: 5, ituz: 8),
        ),
        PrefixRow(
          call: 'JA1',
          dxccId: 339,
          continent: 'AS',
          zones: (cqz: 25, ituz: 45),
        ),
      ]);

    final entries = RankedPoolBuilder.fromDxcc(dxcc: dxcc)
        .build(const ['K1ABC', 'JA1XYZ', 'ZZ9NONE']);

    expect(entries.map((entry) => entry.callsign), ['K1ABC', 'JA1XYZ']);
    expect(entries.first.continent, 'NA');
    expect(entries.last.prefix, 'JA1');
  });

  test('verified preview matches the shared settlement result', () {
    final pack = _referencePack();
    final draft = RankedDraftJournal(
      runId: 'run_1',
      served: const [
        RankedServed(ordinal: 0, atMs: 1200),
        RankedServed(ordinal: 1, atMs: 3000),
      ],
      answers: [
        RankedAnswer(
          ordinal: 0,
          atMs: 1800,
          callsign: pack.items[0].callsign.toLowerCase(),
          exchange: '00${pack.items[0].exchange}',
        ),
        RankedAnswer(
          ordinal: 1,
          atMs: 3700,
          callsign: pack.items[1].callsign,
          exchange: pack.items[1].exchange,
        ),
      ],
    );

    final preview = RankedVerifiedPreview.fromJournal(
      pack: pack,
      journal: draft,
    );
    final direct = settleVerified(
      pack: pack,
      stationContinent: pack.stationContinent,
      served: const [
        ServedEvent(ordinal: 0, atMs: 1200),
        ServedEvent(ordinal: 1, atMs: 3000),
      ],
      answers: [
        AnswerEvent(
          ordinal: 0,
          atMs: 1800,
          callsign: pack.items[0].callsign.toLowerCase(),
          exchange: '00${pack.items[0].exchange}',
        ),
        AnswerEvent(
          ordinal: 1,
          atMs: 3700,
          callsign: pack.items[1].callsign,
          exchange: pack.items[1].exchange,
        ),
      ],
    );

    expect(preview.verifiedScore, direct.verifiedScore);
    expect(preview.verifiedQsoCount, 2);
    expect(preview.normalizedScore, direct.normalizedScore);
    expect(preview.maxScoreForServed, direct.maxScoreForServed);
    expect(preview.hasIntegrityFailure, isFalse);
  });
}
