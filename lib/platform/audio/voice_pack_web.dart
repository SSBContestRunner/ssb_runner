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
  VoicePackRepository();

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
    final slash = filePath.indexOf('/');
    if (slash <= 0) {
      return null;
    }
    final accent = filePath.substring(0, slash);
    final clip = filePath.substring(slash + 1);
    final pack = manifest.packs[accent];
    final range = pack?.entries[clip];
    if (pack == null || range == null || range.length != 2) {
      return null;
    }

    final bytes = await _packBytes(pack);
    if (bytes == null) {
      return null;
    }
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
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      return _VoicePackManifest.fromJson(decoded);
    } catch (error, stackTrace) {
      log.warn(
        'voice pack manifest could not be parsed',
        tag: 'audio',
        error: error,
        stackTrace: stackTrace,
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
    return _fetch(uri);
  }

  Future<Uint8List?> _fetch(Uri uri) async {
    try {
      final response = await web.window.fetch(uri.toString().toJS).toDart;
      if (!response.ok) {
        return null;
      }
      final buffer = await response.arrayBuffer().toDart;
      return buffer.toDart.asUint8List();
    } catch (error, stackTrace) {
      log.warn(
        'voice pack request failed',
        tag: 'audio',
        fields: <String, Object?>{'url': uri.toString()},
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }
}

class _VoicePackManifest {
  const _VoicePackManifest(this.packs);

  final Map<String, _VoicePack> packs;

  factory _VoicePackManifest.fromJson(Map<String, dynamic> json) {
    final rawPacks = json['packs'];
    if (rawPacks is! Map<String, dynamic>) {
      return const _VoicePackManifest(<String, _VoicePack>{});
    }
    return _VoicePackManifest(<String, _VoicePack>{
      for (final entry in rawPacks.entries)
        entry.key: _VoicePack.fromJson(entry.value as Map<String, dynamic>),
    });
  }
}

class _VoicePack {
  const _VoicePack({required this.file, required this.entries});

  final String file;

  /// Clip path relative to the accent → `[offset, length]`.
  final Map<String, List<int>> entries;

  factory _VoicePack.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'];
    return _VoicePack(
      file: json['file'] as String,
      entries: <String, List<int>>{
        if (rawEntries is Map<String, dynamic>)
          for (final entry in rawEntries.entries)
            entry.key: (entry.value as List<dynamic>)
                .map((value) => (value as num).toInt())
                .toList(growable: false),
      },
    );
  }
}

final VoicePackRepository voicePackRepository = VoicePackRepository();
