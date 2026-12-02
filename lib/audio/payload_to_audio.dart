import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:ssb_runner/audio/mp3_to_pcm.dart';
import 'package:ssb_runner/audio/wav_to_pcm.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Root of the shipped, compressed voice library.
///
/// The assets submodule carries MP3 clips under `voice/`; the WAV history was
/// replaced on the `p2-voice-mp3` branch. A `.wav` path still decodes when a
/// caller passes one (tests and the rollback path), but release assets are MP3.
const String _assetRoot = 'assets/voice';

String obtainRstAudioFileName(bool isMe, {bool isCallsignCorrect = true}) {
  if (isMe) {
    return 'EXCH.mp3';
  }

  return isCallsignCorrect ? 'ROGER_YOU_ARE_59.mp3' : '5_9.mp3';
}

Future<Uint8List> loadAssetsPcmData(String filePath) async {
  final cached = _pcmCache[filePath];
  if (cached != null) {
    return cached;
  }

  final bytes = await _loadAssetBytes(filePath);
  if (bytes.isEmpty) {
    return bytes;
  }

  final pcm = await _decodeAsset(filePath, bytes);
  _rememberPcm(filePath, pcm);
  return pcm;
}

/// Loads a clip without the global accent fallback, so callers can run their
/// own fallback chain (the QSO replay RST does this).
Future<Uint8List> loadExactAssetsPcmData(String filePath) async {
  final cached = _pcmCache[filePath];
  if (cached != null) {
    return cached;
  }

  try {
    final bytes = Uint8List.sublistView(
      await rootBundle.load('$_assetRoot/$filePath'),
    );
    final pcm = await _decodeAsset(filePath, bytes);
    _rememberPcm(filePath, pcm);
    return pcm;
  } on FlutterError {
    return Uint8List(0);
  }
}

/// Decoded clips kept in memory.
///
/// `rootBundle.load` does not cache, so without this every replay re-reads and
/// re-decodes the same clip. The cap bounds memory while still covering the
/// characters a session uses.
final Map<String, Uint8List> _pcmCache = <String, Uint8List>{};
const int _maxCachedClips = 256;

/// Whether [filePath] is already decoded in memory.
bool isPcmCached(String filePath) => _pcmCache.containsKey(filePath);

void _rememberPcm(String filePath, Uint8List pcm) {
  if (_pcmCache.length >= _maxCachedClips) {
    _pcmCache.remove(_pcmCache.keys.first);
  }
  _pcmCache[filePath] = pcm;
}

Future<Uint8List> _decodeAsset(String filePath, Uint8List bytes) {
  if (filePath.toLowerCase().endsWith('.wav')) {
    return wavToPcm(bytes);
  }
  return mp3ToPcm(bytes);
}

Future<Uint8List> _loadAssetBytes(String filePath) async {
  try {
    return Uint8List.sublistView(
      await rootBundle.load('$_assetRoot/$filePath'),
    );
  } on FlutterError catch (error, stackTrace) {
    final fallbackPath = _fallbackAssetPath(filePath);

    if (fallbackPath == null) {
      log.error(
        'audio asset missing',
        tag: 'audio',
        fields: <String, Object?>{'path': filePath},
        error: error,
        stackTrace: stackTrace,
      );
      return Uint8List(0);
    }

    log.warn(
      'audio asset missing, using fallback',
      tag: 'audio',
      fields: <String, Object?>{'path': filePath, 'fallback': fallbackPath},
      error: error,
      stackTrace: stackTrace,
    );

    try {
      return Uint8List.sublistView(
        await rootBundle.load('$_assetRoot/$fallbackPath'),
      );
    } on FlutterError catch (fallbackError, fallbackStackTrace) {
      log.error(
        'audio asset and fallback missing',
        tag: 'audio',
        fields: <String, Object?>{'path': filePath, 'fallback': fallbackPath},
        error: fallbackError,
        stackTrace: fallbackStackTrace,
      );
      return Uint8List(0);
    }
  }
}

/// Maps a missing accent-specific clip to a fallback clip.
///
/// Common and number clips keep their category and use the neutral `Global`
/// bundle. Letter clips always fall back to ICAO: Location/Alphabet use the
/// same accent's ICAO set so mixed mode keeps the speaker's accent, while a
/// missing ICAO clip uses the Global ICAO set.
String? _fallbackAssetPath(String filePath) {
  final parts = filePath.split('/');

  if (parts.length < 3 || parts.first == 'Global') {
    return null;
  }

  final accent = parts.first;
  final category = parts[1];
  final fileName = parts.sublist(2).join('/');

  switch (category) {
    case 'Common':
    case 'Number':
      return 'Global/$category/$fileName';
    case 'ICAO':
      return 'Global/ICAO/$fileName';
    case 'Location':
    case 'Alphabet':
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
