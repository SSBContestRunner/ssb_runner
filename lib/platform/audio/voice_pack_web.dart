import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:ssb_runner/logging/app_logger.dart';
import 'package:web/web.dart' as web;

/// Web Voice Pack repository.
///
/// tool/web/builder/bin/build_web.dart aggregates the 559 MP3 clips into one
/// binary per accent plus a small manifest. The manifest doubles as the
/// authoritative existence table, so a missing clip never turns into a 404
/// request.
class VoicePackRepository {
  new();

  static const String _basePath = 'assets/voice_packs';

  /// Available clips as accent-relative paths (`US/ICAO/A.mp3`), or null when
  /// the build did not emit packs (for example `flutter run -d chrome`).
  Future<Set<String>?> availableClipPaths() async {
    final manifest = await _manifest();
    if (manifest == null) {
      return null;
    }
    return <String>{
      for (final entry in manifest.packs.entries)
        for (final clip in entry.value.entries.keys) '${entry.key}/$clip',
    };
  }

  Future<Uint8List?> loadClipBytes(String filePath) async {
    final manifest = await _manifest();
    if (manifest == null) {
      return null;
    }
    final entry = _entryFor(manifest, filePath);
    if (entry == null) {
      return null;
    }

    final bytes = await _packBytes(entry.$1);
    if (bytes == null) {
      return null;
    }
    return _slice(bytes, entry.$2, filePath);
  }

  /// Resolves the pack and its `[offset, length]` range for [filePath].
  (_VoicePack, List<int>)? _entryFor(
    _VoicePackManifest manifest,
    String filePath,
  ) {
    final slash = filePath.indexOf('/');
    if (slash <= 0) {
      return null;
    }
    final pack = manifest.packs[filePath.substring(0, slash)];
    final range = pack?.entries[filePath.substring(slash + 1)];
    if (pack == null || range == null || range.length != 2) {
      return null;
    }
    return (pack, range);
  }

  Uint8List? _slice(Uint8List bytes, List<int> range, String filePath) {
    final start = range[0];
    final length = range[1];
    if (start < 0 || length < 0 || start + length > bytes.length) {
      log.warn(
        'voice pack entry out of range',
        tag: 'audio',
        fields: <String, Object?>{
          'path': filePath,
          'start': start,
          'length': length,
        },
      );
      return null;
    }
    return Uint8List.sublistView(bytes, start, start + length);
  }

  /// Pulls the neutral and common voices first, then the remaining accents.
  /// Each `.bin` is one HTTP request instead of ~100 clip requests.
  Future<void> prefetch() async {
    final manifest = await _manifest();
    if (manifest == null) {
      return;
    }
    final stopwatch = Stopwatch()..start();
    const firstAccents = <String>['Global', 'US'];
    final first = <Future<Uint8List?>>[];
    for (final accent in firstAccents) {
      final pack = manifest.packs[accent];
      if (pack != null) {
        first.add(_packBytes(pack));
      }
    }
    await Future.wait(first);

    final rest = <Future<Uint8List?>>[];
    for (final entry in manifest.packs.entries) {
      if (!firstAccents.contains(entry.key)) {
        rest.add(_packBytes(entry.value));
      }
    }
    await Future.wait(rest);

    log.info(
      'voice packs prefetched',
      tag: 'audio',
      fields: <String, Object?>{
        'packs': manifest.packs.length,
        'durMs': stopwatch.elapsedMilliseconds,
      },
    );
  }

  Future<_VoicePackManifest?> _manifest() =>
      _manifestFuture ??= _loadManifest();

  Future<_VoicePackManifest?>? _manifestFuture;

  Future<_VoicePackManifest?> _loadManifest() async {
    final uri = Uri.base.resolve('$_basePath/manifest.json');
    final bytes = await _fetch(uri);
    if (bytes == null) {
      return null;
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      return _VoicePackManifest.fromJson(decoded);
    } on Object catch (error, stackTrace) {
      log.warn(
        'voice pack manifest could not be parsed',
        tag: 'audio',
        error: CaughtError(error, stackTrace),
      );
      return null;
    }
  }

  Future<Uint8List?> _packBytes(_VoicePack pack) =>
      _packCache[pack.file] ??= _loadPack(pack);

  final Map<String, Future<Uint8List?>> _packCache =
      <String, Future<Uint8List?>>{};

  Future<Uint8List?> _loadPack(_VoicePack pack) async {
    final uri = Uri.base.resolve('$_basePath/${pack.file}');
    return await _fetch(uri);
  }

  Future<Uint8List?> _fetch(Uri uri) async {
    try {
      final response = await web.window.fetch(uri.toString().toJS).toDart;
      if (!response.ok) {
        return null;
      }
      final buffer = await response.arrayBuffer().toDart;
      return buffer.toDart.asUint8List();
    } on Object catch (error, stackTrace) {
      log.warn(
        'voice pack request failed',
        tag: 'audio',
        fields: <String, Object?>{'url': uri.toString()},
        error: CaughtError(error, stackTrace),
      );
      return null;
    }
  }
}

class _VoicePackManifest {
  const new(this.packs);

  factory fromJson(Map<String, Object?> json) {
    final rawPacks = json['packs'];
    if (rawPacks is! Map<String, Object?>) {
      return const _VoicePackManifest(<String, _VoicePack>{});
    }

    final packs = <String, _VoicePack>{};
    for (final entry in rawPacks.entries) {
      packs[entry.key] = _VoicePack.fromJson(entry.value);
    }
    return _VoicePackManifest(packs);
  }

  final Map<String, _VoicePack> packs;
}

class _VoicePack {
  const new({required this.file, required this.entries});

  factory fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('voice pack is not an object');
    }
    final file = json['file'];
    if (file is! String) {
      throw const FormatException('voice pack file is missing');
    }
    return _VoicePack(file: file, entries: _rangesOf(json['entries']));
  }

  final String file;

  /// Clip path relative to the accent → `[offset, length]`.
  final Map<String, List<int>> entries;

  static Map<String, List<int>> _rangesOf(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return <String, List<int>>{};
    }

    final ranges = <String, List<int>>{};
    for (final entry in raw.entries) {
      ranges[entry.key] = _rangeOf(entry.value);
    }
    return ranges;
  }

  static List<int> _rangeOf(Object? raw) {
    if (raw is! List<Object?>) {
      throw const FormatException('voice pack range is not a list');
    }

    final range = <int>[];
    for (final value in raw) {
      if (value is! num) {
        throw const FormatException('voice pack range is not numeric');
      }
      range.add(value.toInt());
    }
    return range;
  }
}

final VoicePackRepository voicePackRepository = VoicePackRepository();
