import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/lbc1.dart';
import 'package:leaderboard_core/src/submission.dart';

const String _submitDomain = 'lb:v1:submit\n';
const String _packDomain = 'lb:v1:pack\n';
const String _boardDomain = 'lb:v1:board\n';

/// Lower-case hex SHA-256 of [bytes].
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// `hex(sha256("lb:v1:submit\n" || LBC1(payloadMap)))`.
///
/// [payload] accepts either a [SubmissionPayload] or a raw canonical payload
/// map with exactly `schemaVersion`, `ticketId`, `runId`, `packHash`,
/// `finishedAtMs`, `served` and `answers`.
String payloadSha256(Object payload) {
  final map = switch (payload) {
    SubmissionPayload() => _canonicalPayloadMap(payload.toPayloadMap()),
    Map<Object?, Object?>() => _canonicalPayloadMap(payload),
    _ => throw ArgumentError(
      'payloadSha256 expects a SubmissionPayload or payload map',
    ),
  };
  return sha256Hex(<int>[...ascii.encode(_submitDomain), ...lbc1Encode(map)]);
}

/// `hex(sha256("lb:v1:pack\n" || LBC1(packMap)))`.
///
/// Only the fourteen Protocol v1 §2.3 pack fields participate; any extra
/// metadata such as `poolEpoch` or `manifestVersion` is ignored so it can never
/// change `packHash`. Structural validation lives in `RankedPack.fromJson` /
/// `RankedPack.decodeBytes`.
String canonicalPackHash(Map<String, Object?> pack) {
  final canonical = <String, Object?>{};
  for (final key in kPackMapFields) {
    if (!pack.containsKey(key)) {
      throw FormatException('pack map is missing required field $key');
    }
    canonical[key] = pack[key];
  }
  return sha256Hex(<int>[
    ...ascii.encode(_packDomain),
    ...lbc1Encode(canonical),
  ]);
}

/// Board key for the eight board dimensions (Protocol v1 §2.2 / §7).
///
/// Returns `"lb1:" + hex(sha256("lb:v1:board\n" || LBC1(boardMap)))`.
String boardKeyFor(Map<String, Object?> dimensions) {
  final canonical = _canonicalBoardMap(dimensions);
  final digest = sha256Hex(<int>[
    ...ascii.encode(_boardDomain),
    ...lbc1Encode(canonical),
  ]);
  return 'lb1:$digest';
}

/// ISO 8601 week key in UTC: `week:YYYY-Www` (Monday start, ISO week year).
String isoWeekKey(int endedAtMs) {
  final instant = _utcInstant(endedAtMs);
  final weekday = instant.weekday; // Monday = 1 .. Sunday = 7
  final thursday = instant.add(Duration(days: 4 - weekday));
  final weekYear = thursday.year;
  final januaryFirst = DateTime.utc(weekYear);
  final dayOfYear = thursday.difference(januaryFirst).inDays + 1;
  final week = ((dayOfYear - 1) ~/ 7) + 1;
  final yearText = weekYear.toString().padLeft(4, '0');
  final weekText = week.toString().padLeft(2, '0');
  return 'week:$yearText-W$weekText';
}

/// UTC month key: `month:YYYY-MM`.
String monthKey(int endedAtMs) {
  final instant = _utcInstant(endedAtMs);
  final yearText = instant.year.toString().padLeft(4, '0');
  final monthText = instant.month.toString().padLeft(2, '0');
  return 'month:$yearText-$monthText';
}

/// All three leaderboard window keys for a run ending at [endedAtMs]:
/// `[all, week:YYYY-Www, month:YYYY-MM]`.
List<String> windowKeysForEndedAt(int endedAtMs) {
  return <String>['all', isoWeekKey(endedAtMs), monthKey(endedAtMs)];
}

DateTime _utcInstant(int endedAtMs) {
  if (endedAtMs < 0 || endedAtMs >= 9007199254740992) {
    throw RangeError.range(endedAtMs, 0, 9007199254740991, 'endedAtMs');
  }
  return DateTime.fromMillisecondsSinceEpoch(endedAtMs, isUtc: true);
}

Map<String, Object?> _canonicalBoardMap(Map<String, Object?> dimensions) {
  final expected = kSupportedBoardDimensions.toSet();
  if (dimensions.length != expected.length ||
      !expected.every(dimensions.containsKey)) {
    throw FormatException(
      'board dimensions must be exactly '
      '${kSupportedBoardDimensions.join(', ')}',
    );
  }
  final result = <String, Object?>{};
  for (final key in const <String>['contestId', 'modeId', 'difficultyId']) {
    final value = dimensions[key];
    if (value is! String || value.isEmpty) {
      throw FormatException('board dimension $key must be a non-empty string');
    }
    result[key] = value;
  }
  final durationBucket = dimensions['durationBucket'];
  if (durationBucket is! String ||
      !RegExp(r'^[0-9]+s$').hasMatch(durationBucket)) {
    throw const FormatException(
      'board dimension durationBucket must look like "1800s"',
    );
  }
  result['durationBucket'] = durationBucket;
  for (final key in const <String>[
    'rulesetVersion',
    'contentVersion',
    'generatorVersion',
    'seedPoolVersion',
  ]) {
    final value = dimensions[key];
    if (key == 'contentVersion') {
      if (value is! String || value.isEmpty) {
        throw FormatException(
          'board dimension $key must be a non-empty string',
        );
      }
      result[key] = value;
      continue;
    }
    if (value is! int || value < 0) {
      throw FormatException('board dimension $key must be an integer >= 0');
    }
    result[key] = value;
  }
  return result;
}

Map<String, Object?> _canonicalPayloadMap(Map<Object?, Object?> raw) {
  const expectedKeys = <String>{
    'schemaVersion',
    'ticketId',
    'runId',
    'packHash',
    'finishedAtMs',
    'served',
    'answers',
  };
  _requireExactKeys(raw, expectedKeys, 'payload');
  final schemaVersion = _requireInt(raw['schemaVersion'], 'schemaVersion');
  if (schemaVersion != kPayloadSchemaVersion) {
    throw FormatException(
      'payload schemaVersion must be $kPayloadSchemaVersion, '
      'got $schemaVersion',
    );
  }
  final served = _canonicalServed(raw['served']);
  final answers = _canonicalAnswers(raw['answers']);
  return <String, Object?>{
    'schemaVersion': schemaVersion,
    'ticketId': _requireNonEmptyString(raw['ticketId'], 'ticketId'),
    'runId': _requireNonEmptyString(raw['runId'], 'runId'),
    'packHash': _requireNonEmptyString(raw['packHash'], 'packHash'),
    'finishedAtMs': _requireInt(raw['finishedAtMs'], 'finishedAtMs'),
    'served': served,
    'answers': answers,
  };
}

List<Object?> _canonicalServed(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('payload served must be a list');
  }
  final result = <Object?>[];
  for (final entry in value) {
    if (entry is! Map<Object?, Object?>) {
      throw const FormatException('served entry must be an object');
    }
    _requireExactKeys(entry, const <String>{'ordinal', 'atMs'}, 'served');
    result.add(<String, Object?>{
      'ordinal': _requireInt(entry['ordinal'], 'served.ordinal'),
      'atMs': _requireInt(entry['atMs'], 'served.atMs'),
    });
  }
  return result;
}

List<Object?> _canonicalAnswers(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('payload answers must be a list');
  }
  final result = <Object?>[];
  for (final entry in value) {
    if (entry is! Map<Object?, Object?>) {
      throw const FormatException('answer entry must be an object');
    }
    _requireExactKeys(entry, const <String>{
      'ordinal',
      'atMs',
      'callsign',
      'exchange',
    }, 'answer');
    result.add(<String, Object?>{
      'ordinal': _requireInt(entry['ordinal'], 'answer.ordinal'),
      'atMs': _requireInt(entry['atMs'], 'answer.atMs'),
      'callsign': _requireString(entry['callsign'], 'answer.callsign'),
      'exchange': _requireString(entry['exchange'], 'answer.exchange'),
    });
  }
  return result;
}

void _requireExactKeys(
  Map<Object?, Object?> map,
  Set<String> expected,
  String label,
) {
  if (map.length != expected.length) {
    throw FormatException('$label must contain exactly ${expected.join(', ')}');
  }
  for (final key in map.keys) {
    if (key is! String || !expected.contains(key)) {
      throw FormatException('$label has an unknown field: $key');
    }
  }
}

int _requireInt(Object? value, String label) {
  if (value is! int) {
    throw FormatException('$label must be an integer');
  }
  return value;
}

String _requireString(Object? value, String label) {
  if (value is! String) {
    throw FormatException('$label must be a string');
  }
  return value;
}

String _requireNonEmptyString(Object? value, String label) {
  final text = _requireString(value, label);
  if (text.isEmpty) {
    throw FormatException('$label must not be empty');
  }
  return text;
}
