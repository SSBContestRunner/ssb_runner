import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/session_random.dart';

// 日本区域实体代码
const List<int> _japan = [339, 177, 192];

// 俄语区实体代码
const List<int> _russianSpeaking = [54, 126, 15, 288, 27, 130, 292];

// 中东区域实体代码
const List<int> middleEast = [
  336,
  378,
  330,
  333,
  348,
  370,
  376,
  391,
  304,
  342,
  384,
  354,
  510,
];

// 南亚区域实体代码
const List<int> _southAsia = [324, 11, 142, 372, 305, 315, 159, 3, 369, 306];

// 东南亚区域实体代码
const List<int> _southeastAsia = [
  387,
  293,
  299,
  46,
  381,
  327,
  375,
  345,
  511,
  312,
  143,
  309,
];

// 英式英语区实体代码
const List<int> _britishEnglish = [
  223,
  279,
  294,
  265,
  114,
  122,
  106,
  150,
  35,
  38,
  147,
  189,
  170,
  34,
  133,
  1,
];

const List<String> _alphabetPhonicLetters = [
  'D',
  'E',
  'G',
  'H',
  'K',
  'O',
  'P',
  'S',
  'T',
];

/// Characters a callsign or serial can contain, used by [AudioLoader.warmUp].
const String _warmUpCharacters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/';

String obtainAccentByDxccId(int dxccId) {
  if (_japan.contains(dxccId)) {
    return 'JP';
  } else if (_russianSpeaking.contains(dxccId)) {
    return 'RU';
  } else if (_britishEnglish.contains(dxccId)) {
    return 'UK';
  } else if (_southAsia.contains(dxccId) || _southeastAsia.contains(dxccId)) {
    return 'IN';
  } else {
    return 'US';
  }
}

const myAudioAccentDir = 'Global';

class AudioLoader {
  SessionRandom? _sessionRandom;

  /// True while [warmUp] is downloading/decoding clips that were not cached.
  ///
  /// The session panel shows a small "loading voice pack" chip instead of
  /// letting the first question appear to hang on a slow network.
  final ValueNotifier<bool> warmingUp = ValueNotifier<bool>(false);

  int _warmUpGeneration = 0;

  /// The phonic directory actually used per character, keyed by accent,
  /// phonic mode and text. The QSO replay persists these so a mixed-mode
  /// replay repeats the exact letters that were heard.
  final Map<String, List<String>> _resolvedPhonicDirs = {};

  /// Installs the session's question random source so mixed-phonic selection is
  /// reproducible. Cleared when the session ends.
  void setSessionRandom(SessionRandom? random) => _sessionRandom = random;

  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async {
    switch (audioPayload) {
      case CommonPayload():
        return await loadAssetsPcmData(
          '$accentDir/Common/${audioPayload.fileName}',
        );
      case CallsignPayload():
        return await _loadCallsign(accentDir, audioPayload);
    }
  }

  Future<Uint8List> _loadCallsign(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    final pieces = await loadCallsignPieces(accentDir, callsignPayload);
    final byteBuilder = BytesBuilder();
    for (final piece in pieces) {
      byteBuilder.add(piece);
    }
    return byteBuilder.toBytes();
  }

  /// Loads a callsign as one PCM clip per character.
  ///
  /// Pile-up uses the pieces to insert a deterministic gap between letters,
  /// which gives each station its own reading rhythm. The resolved phonic
  /// directories are cached exactly as in the joined path, so replay keeps the
  /// same letters.
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    final callsign = callsignPayload.callsign;
    final phonicType = callsignPayload.phonicType;

    final pieces = <Uint8List>[];
    final dirs = <String>[];

    for (final char in callsign.characters) {
      final dir = _charToPhonicDir(accentDir, phonicType, char);
      dirs.add(dir);
      final filePath = _audioPathForDir(dir, char);
      final audioPath = '$accentDir/$filePath';
      pieces.add(await loadAssetsPcmData(audioPath));
    }

    _resolvedPhonicDirs[_phonicDirsKey(accentDir, callsign, phonicType)] = dirs;
    return pieces;
  }

  /// Plays [callsign] with the per-character directories captured during the
  /// session.
  Future<Uint8List> loadCallsignWithDirs(
    String accentDir,
    String callsign,
    List<String> dirs,
  ) async {
    final byteBuilder = BytesBuilder();
    final chars = callsign.characters.toList();

    for (var index = 0; index < chars.length; index++) {
      final char = chars[index];
      final dir = index < dirs.length ? dirs[index] : 'ICAO';
      final filePath = _audioPathForDir(dir, char);
      final pcmData = await loadAssetsPcmData('$accentDir/$filePath');
      byteBuilder.add(pcmData);
    }

    return byteBuilder.toBytes();
  }

  /// Resolves (and caches) the per-character phonic directories for [text].
  /// A cache hit returns exactly what was played; a miss resolves now instead
  /// of guessing.
  List<String> resolvePhonicDirs(
    String accentDir,
    String text,
    PhonicType phonicType,
  ) {
    final key = _phonicDirsKey(accentDir, text, phonicType);
    final cached = _resolvedPhonicDirs[key];
    if (cached != null) {
      return cached;
    }

    final dirs = [
      for (final char in text.characters)
        _charToPhonicDir(accentDir, phonicType, char),
    ];
    _resolvedPhonicDirs[key] = dirs;
    return dirs;
  }

  /// Loads the RST clip for a replay.
  ///
  /// The replay always uses `Common/59.mp3` (D-04), with an explicit fallback
  /// chain instead of the callsign-correctness heuristic in
  /// [obtainRstAudioFileName].
  Future<Uint8List> loadReplayRstAudio(String accentDir) async {
    final candidates = [
      '$accentDir/Common/59.mp3',
      '$accentDir/Common/5_9.mp3',
      'US/Common/59.mp3',
    ];

    for (final path in candidates) {
      final pcm = await loadExactAssetsPcmData(path);
      if (pcm.isNotEmpty) {
        return pcm;
      }
    }

    log.warn(
      'replay RST audio missing, skipping it',
      tag: 'audio.replay',
      fields: <String, Object?>{'accent': accentDir, 'tried': candidates},
    );
    return Uint8List(0);
  }

  /// Preloads the alphabet, digits and portable marker for [accentDirs].
  ///
  /// Runs in the background after a run starts: the first question must not
  /// wait for it. Decoded clips land in the shared PCM cache, so the first
  /// callsign that uses them is served without another asset read.
  Future<void> warmUp({
    required Iterable<String> accentDirs,
    required PhonicType phonicType,
  }) async {
    final stopwatch = Stopwatch()..start();
    final paths = <String>{};

    for (final accentDir in accentDirs) {
      for (final char in _warmUpCharacters.split('')) {
        for (final dir in _warmUpDirs(accentDir, phonicType, char)) {
          paths.add('$accentDir/${_audioPathForDir(dir, char)}');
        }
      }
    }

    final missing = paths.where((path) => !isPcmCached(path)).toList();
    if (missing.isEmpty) {
      return;
    }

    final generation = ++_warmUpGeneration;
    warmingUp.value = true;
    try {
      for (final path in missing) {
        try {
          await loadAssetsPcmData(path);
        } catch (error, stackTrace) {
          log.error(
            'audio warm-up clip failed',
            tag: 'audio',
            fields: <String, Object?>{'path': path},
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    } finally {
      if (_warmUpGeneration == generation) {
        warmingUp.value = false;
      }
    }

    log.info(
      'audio warm-up finished',
      tag: 'audio',
      fields: <String, Object?>{
        'accents': accentDirs.join(','),
        'clips': paths.length,
        'durMs': stopwatch.elapsedMilliseconds,
      },
    );
  }

  List<String> _warmUpDirs(
    String accentDir,
    PhonicType phonicType,
    String char,
  ) {
    if (char == '/') {
      return const <String>['Common'];
    }
    if (char.isNumber()) {
      return const <String>['Number'];
    }
    if (accentDir == myAudioAccentDir) {
      return const <String>['ICAO'];
    }

    return switch (phonicType) {
      PhonicType.standard => const <String>['ICAO'],
      PhonicType.location => const <String>['Location'],
      // Mixed picks per character at run time, so all three sets are useful.
      PhonicType.mixed => const <String>['ICAO', 'Location', 'Alphabet'],
    };
  }

  String _phonicDirsKey(String accentDir, String text, PhonicType phonicType) =>
      '$accentDir|${phonicType.name}|$text';

  String _charToPhonicDir(String assetDir, PhonicType phonicType, String char) {
    if (char == '/') {
      return 'Common';
    }
    if (char.isNumber()) {
      return 'Number';
    }
    return _obtainPhonicDirByType(assetDir, phonicType, char);
  }

  String _audioPathForDir(String dir, String char) {
    if (dir == 'Common') {
      return 'Common/PORTABLE.mp3';
    }
    return '$dir/${char.toUpperCase()}.mp3';
  }

  String _obtainPhonicDirByType(
    String assetDir,
    PhonicType phonicType,
    String char,
  ) {
    if (assetDir == myAudioAccentDir) {
      return 'ICAO';
    }

    switch (phonicType) {
      case PhonicType.standard:
        return 'ICAO';
      case PhonicType.location:
        return 'Location';
      case PhonicType.mixed:
        return _obtainRandomPhonicType(char);
    }
  }

  String _obtainRandomPhonicType(String char) {
    final max = (_alphabetPhonicLetters.contains(char)) ? 3 : 2;
    final random = _sessionRandom;
    final type = random != null
        ? random.nextPhonicType(max)
        : Random().nextInt(max);

    switch (type) {
      case 0:
        return 'ICAO';
      case 1:
        return 'Location';
      case 2:
        return 'Alphabet';
      default:
        return 'ICAO';
    }
  }
}

sealed class AudioPayload {}

class CommonPayload extends AudioPayload {
  final String fileName;

  CommonPayload({required this.fileName});
}

class CallsignPayload extends AudioPayload {
  final String callsign;
  final PhonicType phonicType;

  CallsignPayload({required this.callsign, required this.phonicType});
}

enum PhonicType { standard, location, mixed }
