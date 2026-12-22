import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:ssb_runner/audio/mp3_to_pcm.dart';
import 'package:ssb_runner/audio/wav_to_pcm.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/voice_pack.dart';

/// Root of the shipped, compressed voice library.
///
/// The assets submodule carries MP3 clips under `voice/`; the WAV history was
/// replaced on the `p2-voice-mp3` branch. A `.wav` path still decodes when a
/// caller passes one (tests and the rollback path), but release assets are MP3.
const String _assetRoot = 'assets/voice';

/// File name of the RST exchange clip for one QSO.
///
/// [isMe] selects my own exchange; [isCallsignCorrect] selects the full
/// report versus the bare signal report.
String obtainRstAudioFileName({
  required bool isMe,
  bool isCallsignCorrect = true,
}) {
  if (isMe) {
    return 'EXCH.mp3';
  }

  return isCallsignCorrect ? 'ROGER_YOU_ARE_59.mp3' : '5_9.mp3';
}

Future<Uint8List> loadAssetsPcmData(String filePath) async {
  final epoch = _cacheEpoch;
  final canonical = await _canonicalAssetPath(filePath, epoch);
  if (epoch != _cacheEpoch) {
    return Uint8List(0);
  }
  if (canonical == null) {
    _requestCount++;
    return Uint8List(0);
  }

  _requestCount++;
  final cached = _pcmCache[canonical];
  if (cached != null) {
    _hitCount++;
    _touchPcm(canonical, cached);
    return cached;
  }

  if (_inFlight.containsKey(canonical)) {
    _hitCount++;
  }
  return await _loadShared(canonical, epoch);
}

/// Loads a clip without the global accent fallback, so callers can run their
/// own fallback chain (the QSO replay RST does this).
Future<Uint8List> loadExactAssetsPcmData(String filePath) async {
  final epoch = _cacheEpoch;
  _requestCount++;
  final available = await availableVoiceAssetPaths();
  if (epoch != _cacheEpoch) {
    return Uint8List(0);
  }
  if (available != null && !available.contains(filePath)) {
    return Uint8List(0);
  }

  final cached = _pcmCache[filePath];
  if (cached != null) {
    _hitCount++;
    _touchPcm(filePath, cached);
    return cached;
  }

  if (_inFlight.containsKey(filePath)) {
    _hitCount++;
  }
  return await _loadShared(filePath, epoch);
}

/// Aggregate fetch/decode counters for the latency log.
class AudioLoadStats {
  const new({
    required this.requests,
    required this.hits,
    required this.loads,
    required this.timings,
  });

  final int requests;
  final int hits;

  /// Actual fetches+decodes (a shared in-flight request counts once).
  final int loads;

  /// Wall-clock cost of the fetch and the decode phases, in milliseconds.
  final ({int fetchMs, int decodeMs}) timings;

  double get cacheHitRate => requests == 0 ? 0 : hits / requests;
}

int _requestCount = 0;
int _hitCount = 0;
int _loadCount = 0;
int _fetchMicros = 0;
int _decodeMicros = 0;

/// Snapshot of the current run's asset/decode split.
AudioLoadStats audioLoadStats() => AudioLoadStats(
  requests: _requestCount,
  hits: _hitCount,
  loads: _loadCount,
  timings: (fetchMs: _fetchMicros ~/ 1000, decodeMs: _decodeMicros ~/ 1000),
);

/// Clears the counters at the start of a run.
void resetAudioLoadStats() {
  _requestCount = 0;
  _hitCount = 0;
  _loadCount = 0;
  _fetchMicros = 0;
  _decodeMicros = 0;
}

int _cacheEpoch = 0;

/// Test hook: clears the process-wide caches and optionally shrinks the LRU.
@visibleForTesting
void resetAudioCachesForTest({int maxClips = 640}) {
  _cacheEpoch++;
  _pcmCache.clear();
  _inFlight.clear();
  _canonicalPathCache.clear();
  _availablePathsFuture = null;
  _maxCachedClips = maxClips;
  resetAudioLoadStats();
  rootBundle.clear();
}

/// Available voice clips as accent-relative paths (`US/ICAO/A.mp3`), or null
/// when no manifest is available (tests and `flutter run` before a build).
Future<Set<String>?> availableVoiceAssetPaths() =>
    _availablePathsFuture ??= _loadAvailablePaths();

Future<Set<String>?> _loadAvailablePaths() async {
  // The production Voice Pack manifest is the authoritative table when present.
  final packed = await voicePackRepository.availableClipPaths();
  if (packed != null) {
    return packed;
  }

  try {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    return <String>{
      for (final asset in manifest.listAssets())
        if (asset.startsWith('$_assetRoot/'))
          asset.substring(_assetRoot.length + 1),
    };
  } on Object catch (_) {
    // The test bundle has no AssetManifest; callers fall back to try/load.
    return null;
  }
}

Future<Set<String>?>? _availablePathsFuture;

/// Resolves the real asset path once: a missing clip is rewritten to the same
/// fallback the loader used to discover by failing an HTTP request.
Future<String?> _canonicalAssetPath(String filePath, int epoch) async {
  final mapped = _canonicalPathCache[filePath];
  if (mapped != null) {
    return mapped.isEmpty ? null : mapped;
  }

  final available = await availableVoiceAssetPaths();
  final resolved = available == null
      ? filePath
      : _canonicalize(filePath, available);
  if (epoch == _cacheEpoch) {
    _canonicalPathCache[filePath] = resolved ?? '';
  }
  return resolved;
}

String? _canonicalize(String filePath, Set<String> available) {
  if (available.contains(filePath)) {
    return filePath;
  }
  final fallback = _fallbackAssetPath(filePath);
  if (fallback != null && available.contains(fallback)) {
    return fallback;
  }
  return null;
}

/// Resolved canonical path per requested path; empty means "known missing".
final Map<String, String> _canonicalPathCache = <String, String>{};

/// Decoded clips kept in memory.
///
/// `rootBundle.load` does not cache, so without this every replay re-reads and
/// re-decodes the same clip. The cap covers the whole 559-clip library, so a
/// session never evicts a clip it is still using.
final Map<String, Uint8List> _pcmCache = <String, Uint8List>{};
int _maxCachedClips = 640;

/// Requests for the same canonical path share one load/decode.
final Map<String, Future<Uint8List>> _inFlight = <String, Future<Uint8List>>{};

/// Whether [filePath] is already decoded in memory.
bool isPcmCached(String filePath) {
  final canonical = _canonicalPathCache[filePath] ?? filePath;
  return _pcmCache.containsKey(canonical);
}

void _touchPcm(String filePath, Uint8List pcm) {
  _pcmCache.remove(filePath);
  _pcmCache[filePath] = pcm;
}

void _rememberPcm(String filePath, Uint8List pcm) {
  _pcmCache.remove(filePath);
  while (_pcmCache.length >= _maxCachedClips) {
    _pcmCache.remove(_pcmCache.keys.first);
  }
  _pcmCache[filePath] = pcm;
}

Future<Uint8List> _loadShared(String canonicalPath, int epoch) {
  final existing = _inFlight[canonicalPath];
  if (existing != null) {
    return existing;
  }
  final future = _loadCanonicalBytes(canonicalPath, epoch);
  _inFlight[canonicalPath] = future;
  return future.whenComplete(() {
    if (epoch != _cacheEpoch) {
      return;
    }
    // The tracked future has completed; dropping the map entry is bookkeeping,
    // so its (already completed) value is intentionally discarded.
    _inFlight.remove(canonicalPath)?.ignore();
  });
}

Future<Uint8List> _fetchCanonicalBytes(String filePath, int epoch) async {
  final packed = await voicePackRepository.loadClipBytes(filePath);
  if (packed != null) {
    return packed;
  }
  try {
    return Uint8List.sublistView(
      await rootBundle.load('$_assetRoot/$filePath'),
    );
  } on Object catch (error, stackTrace) {
    if (epoch == _cacheEpoch) {
      log.error(
        'audio asset missing',
        tag: 'audio',
        fields: <String, Object?>{'path': filePath},
        error: CaughtError(error, stackTrace),
      );
    }
    return Uint8List(0);
  }
}

Future<Uint8List> _loadCanonicalBytes(String filePath, int epoch) async {
  _loadCount++;
  final fetchWatch = Stopwatch()..start();
  final bytes = await _fetchCanonicalBytes(filePath, epoch);
  if (epoch != _cacheEpoch) {
    return Uint8List(0);
  }
  fetchWatch.stop();
  _fetchMicros += fetchWatch.elapsedMicroseconds;

  if (bytes.isEmpty) {
    return bytes;
  }

  final decodeWatch = Stopwatch()..start();
  final pcm = await _decodeAsset(filePath, bytes);
  if (epoch != _cacheEpoch) {
    return pcm;
  }
  decodeWatch.stop();
  _decodeMicros += decodeWatch.elapsedMicroseconds;
  _rememberPcm(filePath, pcm);
  return pcm;
}

Future<Uint8List> _decodeAsset(String filePath, Uint8List bytes) {
  if (filePath.toLowerCase().endsWith('.wav')) {
    return wavToPcm(bytes);
  }
  return mp3ToPcm(bytes);
}

/// Categories whose missing clips fall back to the neutral `Global` bundle.
const Set<String> _globalCategories = <String>{'Common', 'Number', 'ICAO'};

/// Letter categories that keep their own accent and fall back to ICAO.
const Set<String> _accentIcaoCategories = <String>{'Location', 'Alphabet'};

/// Maps a missing accent-specific clip to a fallback clip.
///
/// Common and number clips keep their category and use the neutral `Global`
/// bundle. Letter clips always fall back to ICAO: Location/Alphabet use the
/// same accent's ICAO set so mixed mode keeps the speaker's accent, while a
/// missing ICAO clip uses the Global ICAO set.
String? _fallbackAssetPath(String filePath) {
  final parts = filePath.split('/');
  if (parts.length < 3) {
    return null;
  }

  final accent = parts.first;
  if (accent == 'Global') {
    return null;
  }
  final category = parts[1];
  final fileName = parts.sublist(2).join('/');
  return _fallbackFor(accent, category, fileName);
}

String? _fallbackFor(String accent, String category, String fileName) {
  if (_globalCategories.contains(category)) {
    return 'Global/$category/$fileName';
  }
  if (_accentIcaoCategories.contains(category)) {
    return '$accent/ICAO/$fileName';
  }
  return null;
}

RegExp _alpha = RegExp(r'^[a-zA-Z]+$');

extension StringExtension on String {
  bool isNumber() {
    final codeUnit = codeUnitAt(0);
    return codeUnit ^ 0x30 <= 9;
  }

  bool isLetter() {
    return _alpha.hasMatch(this);
  }
}
