import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/capabilities.dart';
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

/// Common exchange phrases warmed up alongside the callsign characters.
///
/// The first group exists in `Global/Common`; the second group is repeated by
/// every regional accent. The asset manifest filters out the ones an accent
/// does not ship; this list is only the no-manifest fallback (design §2.3).
const List<String> _commonClipNames = <String>[
  'AGN',
  'BEFORE',
  'CONTEST',
  'CQ',
  'EXCH',
  'NO_COPY',
  'NR',
  'PORTABLE',
  'TU_QRZ',
  '5_9',
  '59',
  'Again',
  'ONE_MORE_TIME',
  'ROGER_YOU_ARE_59',
  'slash',
];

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
  AudioLoader() {
    // The asset index is shared with the load path; warming it at construction
    // removes the first `AssetManifest` await from the first question.
    unawaited(_primeAssetIndex());
  }

  SessionRandom? _sessionRandom;

  /// Alphabet clips actually present per accent, learned from the asset
  /// manifest. Used to avoid drawing a phonic that would 404 (RU has no `H`).
  final Map<String, Set<String>> _alphabetLetters = <String, Set<String>>{};

  Future<void> _primeAssetIndex() async {
    final available = await availableVoiceAssetPaths();
    if (available == null) {
      return;
    }
    for (final path in available) {
      final parts = path.split('/');
      if (parts.length != 3 || parts[1] != 'Alphabet') {
        continue;
      }
      final letter = parts[2].split('.').first.toUpperCase();
      (_alphabetLetters[parts.first] ??= <String>{}).add(letter);
    }
  }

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
  /// which gives each station its own reading rhythm. The phonic directories
  /// are resolved synchronously before any await, so concurrent loads cannot
  /// reorder the `SessionRandom._phonic` sequence, and then all clips are
  /// fetched in parallel instead of one RTT per character.
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    final callsign = callsignPayload.callsign;
    final phonicType = callsignPayload.phonicType;

    final dirs = _resolveDirsForRound(accentDir, phonicType, callsign);
    final chars = callsign.characters.toList();
    final audioPaths = <String>[
      for (var index = 0; index < chars.length; index++)
        '$accentDir/${_audioPathForDir(dirs[index], chars[index])}',
    ];

    _resolvedPhonicDirs[_phonicDirsKey(accentDir, callsign, phonicType)] = dirs;
    return Future.wait(audioPaths.map(loadAssetsPcmData));
  }

  /// Plays [callsign] with the per-character directories captured during the
  /// session.
  Future<Uint8List> loadCallsignWithDirs(
    String accentDir,
    String callsign,
    List<String> dirs,
  ) async {
    final chars = callsign.characters.toList();
    final pieces = await Future.wait(<Future<Uint8List>>[
      for (var index = 0; index < chars.length; index++)
        loadAssetsPcmData(
          '$accentDir/${_audioPathForDir(
            index < dirs.length ? dirs[index] : 'ICAO',
            chars[index],
          )}',
        ),
    ]);
    return _concatPieces(pieces);
  }

  /// A cache hit returns exactly what was played; a miss resolves now instead
  /// of guessing. Within one question the resolution is locked, so F5/AGN and
  /// partial pile-up replays repeat the same letters instead of re-drawing.
  List<String> resolvePhonicDirs(
    String accentDir,
    String text,
    PhonicType phonicType,
  ) {
    final key = _phonicDirsKey(accentDir, text, phonicType);
    final locked = _roundLockedDirs[key];
    if (locked != null) {
      return locked;
    }
    final cached = _resolvedPhonicDirs[key];
    if (cached != null) {
      return cached;
    }

    final dirs = _resolveDirsNow(accentDir, text, phonicType);
    _resolvedPhonicDirs[key] = dirs;
    return dirs;
  }

  /// Starts a new question. The next resolution draws fresh phonic types and
  /// locks them for the whole round.
  void beginRound() {
    _roundLockedDirs.clear();
  }

  final Map<String, List<String>> _roundLockedDirs = <String, List<String>>{};

  List<String> _resolveDirsForRound(
    String accentDir,
    PhonicType phonicType,
    String text,
  ) {
    final key = _phonicDirsKey(accentDir, text, phonicType);
    final locked = _roundLockedDirs[key];
    if (locked != null) {
      return locked;
    }
    final dirs = _resolveDirsNow(accentDir, text, phonicType);
    _roundLockedDirs[key] = dirs;
    return dirs;
  }

  List<String> _resolveDirsNow(
    String accentDir,
    String text,
    PhonicType phonicType,
  ) => [
    for (final char in text.characters)
      _charToPhonicDir(accentDir, phonicType, char),
  ];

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

  /// Preloads the alphabet, digits, portable marker and common exchange
  /// phrases for [accentDirs].
  ///
  /// Runs in the background after a run starts: the first question must not
  /// wait for it. Decoded clips land in the shared PCM cache, so the first
  /// callsign that uses them is served without another asset read.
  ///
  /// [stage] labels the latency log (`idle_primary`, `idle_secondary`,
  /// `run_catchup`). [reportProgress] is false for the silent idle stages so
  /// the standby screen never shows a loading chip. [isPlaying] enables
  /// playback-aware pacing: while a voice is audible the queue degrades to a
  /// serial one and yields between clips (design §2.3.3).
  Future<void> warmUp({
    required Iterable<String> accentDirs,
    required PhonicType phonicType,
    String stage = 'run_catchup',
    bool reportProgress = true,
    int? concurrency,
    bool Function()? isPlaying,
  }) async {
    final stopwatch = Stopwatch()..start();
    final accents = accentDirs.toList();
    final paths = <String>{};

    for (final accentDir in accents) {
      for (final char in _warmUpCharacters.split('')) {
        for (final dir in _warmUpDirs(accentDir, phonicType, char)) {
          if (dir == 'Alphabet' && !_supportsAlphabet(accentDir, char)) {
            continue;
          }
          paths.add('$accentDir/${_audioPathForDir(dir, char)}');
        }
      }
    }

    // The (Voice Pack or AssetManifest) index filters paths that do not exist,
    // replacing the old per-accent burst of 17 guaranteed 404s.
    final available = await availableVoiceAssetPaths();
    final commonPaths = <String>{};
    for (final accentDir in accents) {
      if (available != null) {
        // Manifest is authoritative: warm every common clip the accent ships,
        // including ones the fallback list does not know about.
        for (final path in available) {
          if (path.startsWith('$accentDir/Common/')) {
            commonPaths.add(path);
          }
        }
      } else {
        for (final name in _commonClipNames) {
          commonPaths.add('$accentDir/Common/$name.mp3');
        }
      }
    }

    final canonical = <String>{};
    for (final path in <String>{...paths, ...commonPaths}) {
      if (available != null && !available.contains(path)) {
        continue;
      }
      if (!isPcmCached(path)) {
        canonical.add(path);
      }
    }

    if (canonical.isEmpty) {
      return;
    }

    final generation = ++_warmUpGeneration;
    if (reportProgress) {
      warmingUp.value = true;
    }
    final busyAtStart = isPlaying?.call() ?? false;
    final effectiveConcurrency = busyAtStart
        ? 1
        : (concurrency ?? (PlatformCapabilities.isWeb ? 8 : 4));
    var throttled = busyAtStart;
    try {
      await _forEachConcurrent(canonical.toList(), effectiveConcurrency, (
        path,
      ) async {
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
        if (isPlaying?.call() ?? false) {
          // Never compete with an audible segment for the audio callback.
          throttled = true;
          await Future<void>.delayed(const Duration(milliseconds: 14));
        }
      });
    } finally {
      if (_warmUpGeneration == generation && reportProgress) {
        warmingUp.value = false;
      }
    }

    log.info(
      'audio warm-up finished',
      tag: 'audio',
      fields: <String, Object?>{
        'accents': accents.join(','),
        'clips': canonical.length,
        'durMs': stopwatch.elapsedMilliseconds,
        'stage': stage,
        'concurrency': effectiveConcurrency,
        'throttled': throttled,
      },
    );
  }

  static Future<void> _forEachConcurrent(
    List<String> paths,
    int concurrency,
    Future<void> Function(String path) action,
  ) async {
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= paths.length) {
          return;
        }
        await action(paths[index]);
      }
    }

    final workers = min(concurrency, paths.length);
    await Future.wait(List.generate(workers, (_) => worker()));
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

  Uint8List _concatPieces(List<Uint8List> pieces) {
    final builder = BytesBuilder(copy: false);
    for (final piece in pieces) {
      builder.add(piece);
    }
    return builder.toBytes();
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
        return _obtainRandomPhonicType(assetDir, char);
    }
  }

  /// Whether [accentDir] ships an `Alphabet/<char>.mp3` clip.
  ///
  /// The manifest is authoritative; before it loads (or in tests without one)
  /// the static letter table is used.
  bool _supportsAlphabet(String accentDir, String char) {
    final letters = _alphabetLetters[accentDir];
    if (letters != null) {
      return letters.contains(char.toUpperCase());
    }
    return _alphabetPhonicLetters.contains(char);
  }

  String _obtainRandomPhonicType(String assetDir, String char) {
    final max = _supportsAlphabet(assetDir, char) ? 3 : 2;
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
