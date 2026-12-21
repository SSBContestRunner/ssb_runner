import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/training/session_random.dart';

part 'audio_loader_phonics.dart';

/// Accent directory the operator's own audio comes from.
const String myAudioAccentDir = 'Global';

/// Reporting and pacing options of one warm-up.
class AudioWarmUpProgress {
  const new({
    this.stage = 'run_catchup',
    this.reportProgress = true,
    this.isPlaying,
  });

  /// Latency-log stage label (`idle_primary`, `idle_secondary`,
  /// `run_catchup`).
  final String stage;

  /// Whether the "loading voice pack" chip is shown. False for the silent idle
  /// stages, so the standby screen never shows a loading chip.
  final bool reportProgress;

  /// Playback probe; while a voice is audible the warm-up yields between clips
  /// (design §2.3.3).
  final bool Function()? isPlaying;
}

/// Which accents and pronunciation mode one warm-up preloads.
class AudioWarmUpRequest {
  const new({
    required this.accentDirs,
    required this.phonicType,
    this.progress = const AudioWarmUpProgress(),
    this.concurrency,
  });

  /// Accents whose clips are preloaded.
  final Iterable<String> accentDirs;

  /// Pronunciation mode the running session uses.
  final PhonicType phonicType;

  /// Reporting and pacing options.
  final AudioWarmUpProgress progress;

  /// Upload concurrency; when null it is derived from [AudioWarmUpProgress].
  final int? concurrency;
}

class AudioLoader {
  new() {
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
  void setSessionRandom(SessionRandom? random) {
    if (!identical(_sessionRandom, random)) {
      _sessionRandom = random;
    }
  }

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
    pieces.forEach(byteBuilder.add);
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
    return await Future.wait(audioPaths.map(loadAssetsPcmData));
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
          '$accentDir/${_audioPathForDir(index < dirs.length ? dirs[index] : 'ICAO', chars[index])}',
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
  /// phrases for [AudioWarmUpRequest.accentDirs].
  ///
  /// Runs in the background after a run starts: the first question must not
  /// wait for it. Decoded clips land in the shared PCM cache, so the first
  /// callsign that uses them is served without another asset read.
  Future<void> warmUp(AudioWarmUpRequest request) async {
    final stopwatch = Stopwatch()..start();
    final accents = request.accentDirs.toList();
    final generation = ++_warmUpGeneration;
    // Set the chip before the manifest await: callers that observe
    // `warmingUp` must not mistake an in-flight warm-up for an idle one.
    _setWarmingUp(generation, request.progress, value: true);

    try {
      // The (Voice Pack or AssetManifest) index filters paths that do not
      // exist, replacing the old per-accent burst of 17 guaranteed 404s.
      final available = await availableVoiceAssetPaths();
      final canonical = _warmUpCanonical(
        accents,
        request.phonicType,
        available,
      );
      if (canonical.isEmpty) {
        return;
      }

      final busyAtStart = request.progress.isPlaying?.call() ?? false;
      final concurrency = _warmUpConcurrency(
        request.concurrency,
        busy: busyAtStart,
      );
      final paced = await _loadWarmUpClips(
        canonical,
        concurrency,
        request.progress.isPlaying,
      );

      log.info(
        'audio warm-up finished',
        tag: 'audio',
        fields: <String, Object?>{
          'accents': accents.join(','),
          'clips': canonical.length,
          'durMs': stopwatch.elapsedMilliseconds,
          'stage': request.progress.stage,
          'concurrency': concurrency,
          'throttled': busyAtStart || paced,
        },
      );
    } finally {
      // Clear the chip only after the finished log so observing false means
      // the warm-up (and its observable side effects) has fully settled.
      _setWarmingUp(generation, request.progress, value: false);
    }
  }

  /// Effective upload concurrency: serial while a voice is audible.
  int _warmUpConcurrency(int? requested, {required bool busy}) {
    if (busy) {
      return 1;
    }
    return requested ?? (PlatformCapabilities.isWeb ? 8 : 4);
  }

  /// Shows or clears the "loading voice pack" chip for [generation].
  void _setWarmingUp(
    int generation,
    AudioWarmUpProgress progress, {
    required bool value,
  }) {
    if (progress.reportProgress && _warmUpGeneration == generation) {
      warmingUp.value = value;
    }
  }

  /// Loads every clip in [canonical]; returns true when pacing kicked in.
  Future<bool> _loadWarmUpClips(
    Set<String> canonical,
    int concurrency,
    bool Function()? isPlaying,
  ) async {
    var paced = false;
    await _forEachConcurrent(canonical.toList(), concurrency, (path) async {
      await _loadWarmUpClip(path);
      if (isPlaying?.call() ?? false) {
        // Never compete with an audible segment for the audio callback.
        paced = true;
        await Future<void>.delayed(const Duration(milliseconds: 14));
      }
    });
    return paced;
  }

  Future<void> _loadWarmUpClip(String path) async {
    try {
      await loadAssetsPcmData(path);
    } on Object catch (error, stackTrace) {
      log.error(
        'audio warm-up clip failed',
        tag: 'audio',
        fields: <String, Object?>{'path': path},
        error: CaughtError(error, stackTrace),
      );
    }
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

  Uint8List _concatPieces(List<Uint8List> pieces) {
    final builder = BytesBuilder(copy: false);
    pieces.forEach(builder.add);
    return builder.toBytes();
  }
}

sealed class AudioPayload;

class CommonPayload extends AudioPayload {
  new({required this.fileName});

  final String fileName;
}

class CallsignPayload extends AudioPayload {
  new({required this.callsign, required this.phonicType});

  final String callsign;
  final PhonicType phonicType;
}

enum PhonicType { standard, location, mixed }
