import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';

/// Repository root found by walking up from the package directory.
String repoRootPath() {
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

String fixturePath(String relative) =>
    '${repoRootPath()}/fixtures/leaderboard/v1/$relative';

Map<String, Object?> readJsonMap(String path) {
  final decoded = jsonDecode(File(path).readAsStringSync());
  return asMap(decoded);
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
  throw StateError('Expected a JSON object, got ${value.runtimeType}');
}

List<Object?> asList(Object? value) {
  if (value is List<Object?>) {
    return value;
  }
  throw StateError('Expected a JSON array, got ${value.runtimeType}');
}

Map<String, Object?> loadVectors() => readJsonMap(fixturePath('vectors.json'));

Uint8List readBytes(String relative) =>
    File(fixturePath(relative)).readAsBytesSync();

RankedPack packFromVectors(Map<String, Object?> vectors, String name) {
  final packs = asMap(vectors['packs']);
  return RankedPack.fromJson(asMap(packs[name]));
}

List<ServedEvent> servedEventsFromJson(Object? raw) => <ServedEvent>[
  for (final entry in asList(raw)) ServedEvent.fromJson(asMap(entry)),
];

List<AnswerEvent> answersFromJson(Object? raw) => <AnswerEvent>[
  for (final entry in asList(raw)) AnswerEvent.fromJson(asMap(entry)),
];
