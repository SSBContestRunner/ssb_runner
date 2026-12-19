import 'dart:convert';
import 'dart:io';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

String repoRoot() => findRepoRoot(startPath: Directory.current.path);

String fixturePath(String relative) =>
    '${repoRoot()}/fixtures/leaderboard/$relative';

Map<String, Object?> readJsonMap(String path) {
  final decoded = jsonDecode(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw StateError('Expected JSON object in $path');
  }
  return decoded;
}

Map<String, Object?> asMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map<Object?, Object?>) {
    return <String, Object?>{
      for (final entry in value.entries) entry.key! as String: entry.value,
    };
  }
  throw StateError('Expected map, got ${value.runtimeType}');
}

List<Object?> asList(Object? value) {
  if (value is List<Object?>) {
    return value;
  }
  throw StateError('Expected list, got ${value.runtimeType}');
}

/// Synthetic pool with one prefix per continent and valid normalized truth.
PoolIndex syntheticPoolIndex({int perContinent = 12}) {
  const prefixes = <String, String>{
    'AF': '5A',
    'AS': 'JA1',
    'EU': 'DL1',
    'NA': 'K1',
    'OC': 'VK2',
    'SA': 'PY1',
  };
  const dxccIds = <String, int>{
    'AF': 1,
    'AS': 2,
    'EU': 3,
    'NA': 4,
    'OC': 5,
    'SA': 6,
  };
  final byContinent = <String, List<PoolEntry>>{
    for (final continent in kContinentCodes) continent: <PoolEntry>[],
  };
  final dxcc = <String, int>{};
  for (final continent in kContinentCodes) {
    final prefix = prefixes[continent]!;
    for (var index = 0; index < perContinent; index++) {
      final callsign =
          '$prefix${index.toString().padLeft(3, '0')}'
          '${String.fromCharCode(65 + index % 26)}';
      expectNormalized(callsign);
      byContinent[continent]!.add(
        PoolEntry(callsign: callsign, prefix: prefix, continent: continent),
      );
      dxcc[callsign] = dxccIds[continent]!;
    }
  }
  for (final list in byContinent.values) {
    list.sort((a, b) => a.callsign.compareTo(b.callsign));
  }
  return PoolIndex(entriesByContinent: byContinent, dxccIdByCallsign: dxcc);
}

void expectNormalized(String callsign) {
  if (normalizeCallsign(callsign) != callsign) {
    throw StateError('Synthetic callsign is not normalized truth: $callsign');
  }
}

ContentLatencyManifest fixtureManifest() =>
    loadContentLatencyFixture(repoRoot()).manifest;

/// Fixed quality baseline matching the synthetic pool's 16-item variants.
const QualityBaseline kSyntheticBaseline = QualityBaseline(
  maxScoreMedian: 240,
  uniquePrefixCountMedian: 6,
  expectedBase: 2.5,
  sampleCount: 6,
  source: 'test_fixture',
);

BatchInputs smallBatchInputs({
  String contentLatencySha =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  Map<String, int>? targets,
  int packLength = 16,
  int maxCandidatesPerContinent = 4,
  QualityBaseline? baseline = kSyntheticBaseline,
  List<String> historyPackHashes = const <String>[],
  bool enforceDurationCoverage = false,
  bool requireAllContinents = true,
}) {
  return BatchInputs(
    sdkVersion: 'test-sdk',
    contentVersion: kContentVersion,
    contentLatencyManifestSha256: contentLatencySha,
    generatorVersion: kGeneratorVersion,
    rulesetVersion: kRulesetVersion,
    seedPoolVersion: kSeedPoolVersion,
    poolEpoch: 1,
    packLength: packLength,
    targetCountsPerContinent:
        targets ?? <String, int>{for (final c in kContinentCodes) c: 1},
    maxCandidatesPerContinent: maxCandidatesPerContinent,
    qualityBandwidthVersion: kQualityBandwidthVersion,
    simulationModelVersion: kSimulationModelVersion,
    manifestVersion: 1,
    manifestIssuedAt: 1767225600000,
    manifestExpiresAt: 1782777600000,
    manifestMinVersion: 1,
    qualityBaselineOverride: baseline,
    historyPackHashes: historyPackHashes,
    requireAllContinents: requireAllContinents,
    enforceDurationCoverage: enforceDurationCoverage,
  );
}

String _nonceHex(int seed, int index) =>
    '${seed.toString().padLeft(2, '0')}${index.toString().padLeft(2, '0')}'
    '${'ab' * 14}';

ScriptedBatchRandomSource smallScriptedRandom() {
  const nonces = <String>[
    '01010101010101010101010101010101',
    '02020202020202020202020202020202',
    '03030303030303030303030303030303',
    '04040404040404040404040404040404',
    '05050505050505050505050505050505',
    '06060606060606060606060606060606',
  ];
  return ScriptedBatchRandomSource(
    questionSeeds: const <int>[42, 43, 44, 45, 46, 47, 48, 49],
    variantNonces: <String>[
      ...nonces,
      for (var seed = 1; seed < 8; seed++)
        for (var i = 0; i < 6; i++) _nonceHex(seed, i),
    ],
    uint32Values: <int>[for (var i = 0; i < 200; i++) 1001 + i],
  );
}
