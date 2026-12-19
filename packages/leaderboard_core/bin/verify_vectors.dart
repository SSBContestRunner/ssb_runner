import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';

/// Protocol v1 golden-vector verifier.
///
/// Prints PASS/FAIL per category and exits non-zero when any category fails.
Future<void> main(List<String> args) async {
  final repoRoot = _repoRoot();
  final fixtureDir = '$repoRoot/fixtures/leaderboard/v1';
  final vectors = _readMap('$fixtureDir/vectors.json');
  final checks = <String, List<String>>{
    'constants': _checkConstants(vectors),
    'normalization': _checkNormalization(vectors),
    'packs': _checkPacks(vectors, fixtureDir),
    'payloads': _checkPayloads(vectors),
    'scoring': _checkScoring(vectors),
    'timeline': _checkTimeline(vectors),
    'board': _checkBoard(vectors),
    'manifest': await _checkManifest(vectors, fixtureDir),
  };
  var failed = 0;
  for (final entry in checks.entries) {
    if (entry.value.isEmpty) {
      stdout.writeln('PASS ${entry.key}');
    } else {
      failed++;
      stdout.writeln('FAIL ${entry.key}');
      for (final message in entry.value) {
        stdout.writeln('  - $message');
      }
    }
  }
  stdout.writeln(
    '${checks.length - failed}/${checks.length} categories passed',
  );
  if (failed > 0) {
    exitCode = 1;
  }
}

List<String> _checkConstants(Map<String, Object?> vectors) {
  final errors = <String>[];
  final constants = _asMap(vectors['constants']);
  final expected = <String, Object?>{
    'protocolVersion': kProtocolVersion,
    'rulesetVersion': kRulesetVersion,
    'generatorVersion': kGeneratorVersion,
    'contentVersion': kContentVersion,
    'seedPoolVersion': kSeedPoolVersion,
  };
  for (final entry in expected.entries) {
    if (vectors[entry.key] != entry.value) {
      errors.add(
        '${entry.key}: expected ${entry.value}, got ${vectors[entry.key]}',
      );
    }
  }
  final constantExpectations = <String, Object?>{
    'startGraceMs': kStartGraceMs,
    'submitGraceMs': kSubmitGraceMs,
    'clockToleranceMs': kClockToleranceMs,
    'durationSeconds': kDurationSeconds,
    'durationMs': kDurationMs,
    'expiresAfterIssueMs': kExpiresAfterIssueMs,
    'firstServedMaxMs': kFirstServedMaxMs,
    'malformedAttemptLimit': kMalformedAttemptLimit,
    'payloadMaxBytes': kPayloadMaxBytes,
    'rawFieldMaxChars': kRawFieldMaxChars,
    'consentVersion': kConsentVersion,
  };
  for (final entry in constantExpectations.entries) {
    if (constants[entry.key] != entry.value) {
      errors.add(
        'constants.${entry.key}: expected ${entry.value}, '
        'got ${constants[entry.key]}',
      );
    }
  }
  return errors;
}

List<String> _checkNormalization(Map<String, Object?> vectors) {
  final errors = <String>[];
  final cases = _asList(vectors['normalization']);
  for (var i = 0; i < cases.length; i++) {
    final entry = _asMap(cases[i]);
    final input = entry['input']! as String;
    final ok = entry['ok']! as bool;
    final kind = entry['kind']! as String;
    final contestId = entry['contestId'] as String?;
    final String? actual;
    final bool valid;
    if (kind == 'callsign') {
      actual = normalizeCallsign(input);
      valid = isValidCallsign(input);
    } else {
      actual = normalizeExchange(input, contestId!);
      valid = isValidExchange(input, contestId);
    }
    final expected = ok ? entry['normalized'] as String? : null;
    if (actual != expected || valid != ok) {
      final wanted = ok ? expected : 'reject';
      errors.add('case $i ($kind $input): expected $wanted, got $actual');
    }
  }
  return errors;
}

List<String> _checkPacks(Map<String, Object?> vectors, String fixtureDir) {
  final errors = <String>[];
  final packs = _asMap(vectors['packs']);
  for (final name in const <String>['small', 'legacy']) {
    final pack = RankedPack.fromJson(_asMap(packs[name]));
    final expected = _asMap(_asMap(packs['hashes'])[name]);
    if (pack.packHash != expected['packHash']) {
      errors.add('$name packHash mismatch');
    }
    if (pack.objectSha256 != expected['objectSha256']) {
      errors.add('$name objectSha256 mismatch');
    }
    if (pack.objectKey != expected['objectKey']) {
      errors.add('$name objectKey mismatch');
    }
    final bytes = File('$fixtureDir/pack.$name.lbp1.bin').readAsBytesSync();
    if (!_bytesEqual(pack.encodeBytes(), bytes)) {
      errors.add('$name LBP1 bytes mismatch');
    }
    if (pack.encodeBytes().length != expected['bytesLength']) {
      errors.add('$name LBP1 length mismatch');
    }
    final decoded = RankedPack.decodeBytes(bytes);
    if (decoded.packHash != pack.packHash ||
        decoded.encodeBytes().length != bytes.length) {
      errors.add('$name strict decode roundtrip mismatch');
    }
  }
  final smallMap = _asMap(packs['small']);
  final baseHash = canonicalPackHash(smallMap);
  for (final raw in _asList(packs['hashSensitivity'])) {
    final entry = _asMap(raw);
    final field = entry['field']! as String;
    final changed = Map<String, Object?>.of(smallMap)..[field] = entry['value'];
    final differs = canonicalPackHash(changed) != baseHash;
    if (differs != entry['differsFromSmall']) {
      errors.add(
        'hash sensitivity $field expected ${entry['differsFromSmall']}',
      );
    }
  }
  return errors;
}

List<String> _checkPayloads(Map<String, Object?> vectors) {
  final errors = <String>[];
  for (final raw in _asList(vectors['payloads'])) {
    final entry = _asMap(raw);
    final payloadMap = _asMap(entry['payload']);
    final actual = payloadSha256(payloadMap);
    if (actual != entry['sha256']) {
      errors.add('payload ${entry['name']} hash mismatch');
    }
    final typed = SubmissionPayload(
      ticketId: payloadMap['ticketId']! as String,
      runId: payloadMap['runId']! as String,
      packHash: payloadMap['packHash']! as String,
      finishedAtMs: payloadMap['finishedAtMs']! as int,
      served: <ServedEvent>[
        for (final item in _asList(payloadMap['served']))
          ServedEvent.fromJson(_asMap(item)),
      ],
      answers: <AnswerEvent>[
        for (final item in _asList(payloadMap['answers']))
          AnswerEvent.fromJson(_asMap(item)),
      ],
    );
    if (typed.sha256 != entry['sha256']) {
      errors.add('typed payload ${entry['name']} hash mismatch');
    }
  }
  return errors;
}

List<String> _checkScoring(Map<String, Object?> vectors) {
  final errors = <String>[];
  final packs = _asMap(vectors['packs']);
  for (final raw in _asList(vectors['scoring'])) {
    final entry = _asMap(raw);
    final pack = RankedPack.fromJson(_asMap(packs[entry['pack']! as String]));
    final result = settleVerified(
      pack: pack,
      stationContinent: entry['stationContinent']! as String,
      served: _served(entry['served']),
      answers: _answers(entry['answers']),
    );
    final expected = _asMap(entry['expected']);
    final checks = <String, Object?>{
      'verifiedScore': result.verifiedScore,
      'verifiedQsoCount': result.verifiedQsoCount,
      'normalizedScore': result.normalizedScore,
      'correctBase': result.correctBase,
      'correctMultipliers': result.correctMultipliers,
      'penalizedBase': result.penalizedBase,
      'penalizedCount': result.penalizedCount,
      'nilCount': result.nilCount,
      'maxScoreForServed': result.maxScoreForServed,
    };
    for (final check in checks.entries) {
      if (check.value != expected[check.key]) {
        errors.add(
          '${entry['name']}.${check.key}: expected ${expected[check.key]}, '
          'got ${check.value}',
        );
      }
    }
    if (!_listEquals(
      result.dedupedServedOrdinals,
      _intList(expected['dedupedServedOrdinals']),
    )) {
      errors.add('${entry['name']}.dedupedServedOrdinals mismatch');
    }
    if (!_listEquals(
      result.dedupedAnswerOrdinals,
      _intList(expected['dedupedAnswerOrdinals']),
    )) {
      errors.add('${entry['name']}.dedupedAnswerOrdinals mismatch');
    }
  }
  return errors;
}

List<String> _checkTimeline(Map<String, Object?> vectors) {
  final errors = <String>[];
  final pack = RankedPack.fromJson(_asMap(_asMap(vectors['packs'])['small']));
  for (final raw in _asList(vectors['timeline'])) {
    final entry = _asMap(raw);
    final input = _asMap(entry['input']);
    final result = validateTimeline(
      TimelineInput(
        issuedAt: input['issuedAt']! as int,
        startedAt: input['startedAt'] as int?,
        expiresAt: input['expiresAt']! as int,
        now: input['now']! as int,
        finishedAtMs: input['finishedAtMs']! as int,
        served: _served(input['served']),
        answers: _answers(input['answers']),
        pack: pack,
      ),
    );
    final expected = _asMap(entry['expected']);
    final ok = expected['ok']! as bool;
    if (result.ok != ok || (!ok && result.code != expected['code'])) {
      errors.add(
        '${entry['name']}: expected ok=$ok code=${expected['code']}, '
        'got ok=${result.ok} code=${result.code}',
      );
    }
  }
  return errors;
}

List<String> _checkBoard(Map<String, Object?> vectors) {
  final errors = <String>[];
  final board = _asMap(vectors['board']);
  if (boardKeyFor(_asMap(board['inputs'])) != board['boardKey']) {
    errors.add('boardKey mismatch');
  }
  for (final raw in _asList(board['windowCases'])) {
    final entry = _asMap(raw);
    final endedAtMs = entry['endedAtMs']! as int;
    if (isoWeekKey(endedAtMs) != entry['week']) {
      errors.add('week key mismatch for $endedAtMs');
    }
    if (monthKey(endedAtMs) != entry['month']) {
      errors.add('month key mismatch for $endedAtMs');
    }
    if (!_listEquals(windowKeysForEndedAt(endedAtMs), <String>[
      entry['all']! as String,
      entry['week']! as String,
      entry['month']! as String,
    ])) {
      errors.add('window keys mismatch for $endedAtMs');
    }
  }
  return errors;
}

Future<List<String>> _checkManifest(
  Map<String, Object?> vectors,
  String fixtureDir,
) async {
  final errors = <String>[];
  final manifestSection = _asMap(vectors['manifest']);
  final unsigned = _asMap(manifestSection['unsigned']);
  final bytes = canonicalManifestBytes(unsigned);
  if (sha256Hex(bytes) != manifestSection['canonicalBytesSha256']) {
    errors.add('canonical manifest bytes digest mismatch');
  }
  final signed = _readMap('$fixtureDir/manifest.test.json');
  final publicKey = manifestSection['publicKeyBase64Url']! as String;
  if (!await verifyManifestSignature(
    manifest: signed,
    publicKeyBase64Url: publicKey,
  )) {
    errors.add('manifest signature did not verify');
  }
  final tampered = Map<String, Object?>.of(signed)
    ..['expiresAt'] = (signed['expiresAt']! as int) + 1;
  if (await verifyManifestSignature(
    manifest: tampered,
    publicKeyBase64Url: publicKey,
  )) {
    errors.add('tampered manifest still verified');
  }
  final key = _readMap('$fixtureDir/test_signing_key.json');
  final seed = _hexBytes(key['seedHex']! as String);
  final signature = await signManifestBytes(bytes, seed);
  if (encodeBase64UrlNoPad(signature) != signed['signature']) {
    errors.add('signManifestBytes did not reproduce the fixture signature');
  }
  return errors;
}

List<ServedEvent> _served(Object? raw) => <ServedEvent>[
  for (final item in _asList(raw)) ServedEvent.fromJson(_asMap(item)),
];

List<AnswerEvent> _answers(Object? raw) => <AnswerEvent>[
  for (final item in _asList(raw)) AnswerEvent.fromJson(_asMap(item)),
];

String _repoRoot() {
  var directory = Directory.current.absolute;
  while (true) {
    if (File('${directory.path}/fixtures/leaderboard/v1/vectors.json')
        .existsSync()) {
      return directory.path;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Could not locate fixtures/leaderboard/v1');
    }
    directory = parent;
  }
}

Map<String, Object?> _readMap(String path) =>
    _asMap(jsonDecode(File(path).readAsStringSync()));

Map<String, Object?> _asMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map<Object?, Object?>) {
    return <String, Object?>{
      for (final entry in value.entries) entry.key! as String: entry.value,
    };
  }
  throw StateError('Expected JSON object, got ${value.runtimeType}');
}

List<Object?> _asList(Object? value) {
  if (value is List<Object?>) {
    return value;
  }
  throw StateError('Expected JSON array, got ${value.runtimeType}');
}

List<int> _intList(Object? raw) => <int>[
  for (final value in _asList(raw)) value! as int,
];

bool _listEquals<T>(List<T> left, List<T> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) {
      return false;
    }
  }
  return true;
}

bool _bytesEqual(List<int> left, List<int> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) {
      return false;
    }
  }
  return true;
}

Uint8List _hexBytes(String hex) {
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}
