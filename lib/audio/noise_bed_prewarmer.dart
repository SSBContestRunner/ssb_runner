import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/ssb_sim_layers.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/difficulty/difficulty_versions.dart';

/// Inputs besides the audio seed that must match for a prepared bed to be
/// reusable: bed fingerprint, render algorithm version, sample rate and loop
/// duration.
@immutable
class _NoiseBedIdentity {
  const new({
    required this.fingerprint,
    required this.algorithmVersion,
    required this.sampleRate,
    required this.durationMs,
  });

  factory forDifficulty(
    ResolvedDifficulty resolved, {
    Duration duration = SsbChannelSession.defaultBedDuration,
  }) => _NoiseBedIdentity(
    fingerprint: resolved.bedFingerprint,
    algorithmVersion: DifficultyVersions.bedAlgorithm,
    sampleRate: const SsbSessionConfig().sampleRate,
    durationMs: duration.inMilliseconds,
  );

  /// Fingerprint that covers only the inputs shaping the rendered bed PCM.
  final String fingerprint;
  final int algorithmVersion;
  final int sampleRate;
  final int durationMs;

  @override
  bool operator ==(Object other) =>
      other is _NoiseBedIdentity && _sameIdentity(other);

  bool _sameIdentity(_NoiseBedIdentity other) => <bool>[
    other.fingerprint == fingerprint,
    other.algorithmVersion == algorithmVersion,
    other.sampleRate == sampleRate,
    other.durationMs == durationMs,
  ].every((same) => same);

  @override
  int get hashCode =>
      Object.hash(fingerprint, algorithmVersion, sampleRate, durationMs);
}

/// One rendered receiver floor held ready for the next run.
class PreparedNoiseBed {
  const new({
    required this.difficulty,
    required this.audioSeed,
    required this.result,
  });

  /// Effective difficulty the bed was rendered for (identity + config).
  final ResolvedDifficulty difficulty;
  final int audioSeed;

  /// The rendered floor: PCM, measured RMS and whether it rendered off thread.
  final NoiseBedRenderResult result;

  _NoiseBedIdentity get _identity =>
      _NoiseBedIdentity.forDifficulty(difficulty);

  /// 24 kHz mono PCM16 little-endian.
  Uint8List get pcm => result.pcm;

  /// Post-render RMS of the floor, in full-scale units.
  double get rms => result.rms;

  /// Whether the render ran off the UI isolate/thread.
  bool get offMainThread => result.offMainThread;

  /// Whether this bed matches the effective [resolved] difficulty and seed.
  bool matches(ResolvedDifficulty resolved, int audioSeed) =>
      audioSeed == this.audioSeed &&
      _NoiseBedIdentity.forDifficulty(resolved) == _identity;
}

/// One in-flight [NoiseBedPrewarmer.prepare] request.
typedef _PrepareJob = ({
  ResolvedDifficulty difficulty,
  _NoiseBedIdentity identity,
  int audioSeed,
  int generation,
  Completer<void> completer,
  bool Function()? isAudioActive,
});

/// Idle-time receiver bed prewarmer (design §2.1).
///
/// A single slot holds the bed for the difficulty/seed that the next run is
/// most likely to use. Rendering happens while the app idles or while a
/// previous run is still running, so a RUN tap only has to play an already
/// uploaded source. A miss is not fatal: the player falls back to the bounded
/// sync gate and the progressive two-stage bed.
class NoiseBedPrewarmer {
  new({NoiseBedRenderer? renderer})
    : _renderer = renderer ?? createNoiseBedRenderer();

  final NoiseBedRenderer _renderer;

  /// Called when a render completes, so the player can upload the floor during
  /// the idle window instead of at the start tap.
  void Function(PreparedNoiseBed prepared)? onPrepared;

  PreparedNoiseBed? _prepared;
  Completer<void>? _inFlight;
  _NoiseBedIdentity? _inFlightIdentity;
  int? _inFlightAudioSeed;
  int _generation = 0;

  /// Whether the prepared random candidate has already been handed to a run.
  bool _seedClaimed = false;

  PreparedNoiseBed? get prepared => _prepared;

  bool get isPreparing => _inFlight != null;

  /// The renderer shared by every component that needs a receiver floor.
  ///
  /// On web this is the single long-lived worker: the app must inject this
  /// instance instead of creating a second renderer, otherwise the first
  /// fallback render cold-starts a second worker.
  NoiseBedRenderer get renderer => _renderer;

  /// The bed prepared for exactly [difficulty] and [audioSeed], or null.
  PreparedNoiseBed? preparedFor(ResolvedDifficulty difficulty, int audioSeed) {
    final prepared = _prepared;
    if (prepared == null || !prepared.matches(difficulty, audioSeed)) {
      return null;
    }
    return prepared;
  }

  /// The stand-by bed for [difficulty], ignoring its seed.
  ///
  /// Read-only: unlike [claimAudioSeed] it never marks the candidate as claimed,
  /// so a replay can reuse the standby floor without stealing the seed the next
  /// training run is about to take.
  PreparedNoiseBed? preparedForDifficulty(ResolvedDifficulty difficulty) {
    final prepared = _prepared;
    if (prepared == null ||
        prepared._identity != _NoiseBedIdentity.forDifficulty(difficulty) ||
        prepared.pcm.isEmpty) {
      return null;
    }
    return prepared;
  }

  /// Claims the prepared random seed for the next run.
  ///
  /// Only used when the audio seed is not locked and no pending seed or replay
  /// is armed. Claiming keeps the generated seed truly random (it is recorded
  /// in the run metadata as usual) while guaranteeing the prewarmed bed
  /// matches, and prevents two runs from reusing one candidate.
  int? claimAudioSeed(ResolvedDifficulty difficulty) {
    final prepared = _prepared;
    if (prepared == null ||
        prepared._identity != _NoiseBedIdentity.forDifficulty(difficulty) ||
        _seedClaimed) {
      return null;
    }
    _seedClaimed = true;
    return prepared.audioSeed;
  }

  /// Renders and stores the bed for [difficulty] / [audioSeed].
  ///
  /// A repeated request for the current slot is a no-op. A newer request
  /// supersedes an in-flight render: the stale render is discarded instead of
  /// silently swallowing the new seed, which would leave the slot holding a
  /// floor the next run cannot use. A difficulty with every environment source
  /// off bypasses rendering entirely and stores an empty bed.
  Future<void> prepare({
    required ResolvedDifficulty difficulty,
    required int audioSeed,
    bool Function()? isAudioActive,
  }) {
    final override = debugNoiseBedPrepareOverride;
    if (override != null) {
      return override(difficulty, audioSeed);
    }
    final identity = _NoiseBedIdentity.forDifficulty(difficulty);
    final current = _prepared;
    if (current != null &&
        current.audioSeed == audioSeed &&
        current._identity == identity &&
        current.pcm.isNotEmpty) {
      return Future<void>.value();
    }
    final existing = _inFlight;
    if (existing != null &&
        _inFlightIdentity == identity &&
        _inFlightAudioSeed == audioSeed) {
      return existing.future;
    }
    if (existing != null) {
      // Release the waiters of the superseded slot before replacing it; its
      // result is dropped by the generation check in [_renderPrepared].
      _complete(existing);
    }

    final generation = ++_generation;
    final completer = Completer<void>();
    _inFlight = completer;
    _inFlightIdentity = identity;
    _inFlightAudioSeed = audioSeed;
    _seedClaimed = false;
    unawaited(
      _runPrepare((
        difficulty: difficulty,
        identity: identity,
        audioSeed: audioSeed,
        generation: generation,
        completer: completer,
        isAudioActive: isAudioActive,
      )),
    );
    return completer.future;
  }

  Future<void> _runPrepare(_PrepareJob job) async {
    try {
      final prepared = await _renderPrepared(job);
      if (prepared == null) {
        return;
      }
      _prepared = prepared;
      onPrepared?.call(prepared);
    } on Object catch (_) {
      // Prewarming is opportunistic: a failure just leaves the slot empty
      // and the player's sync gate handles the cold path.
    } finally {
      _complete(job.completer);
    }
  }

  /// Renders the bed for [job], or null when the slot was superseded.
  Future<PreparedNoiseBed?> _renderPrepared(_PrepareJob job) async {
    final NoiseBedRenderResult result;
    if (!job.difficulty.noise.environment.active) {
      // Every environment source is off: no bed to render or upload.
      result = NoiseBedRenderResult(
        pcm: Uint8List(0),
        rms: 0,
        offMainThread: true,
      );
    } else {
      result = await _renderer.render(
        SsbChannelSession.simConfigForResolved(job.difficulty, job.audioSeed),
        Duration(milliseconds: job.identity.durationMs),
        isAudioActive: job.isAudioActive,
      );
    }
    if (job.generation != _generation) {
      return null;
    }
    return PreparedNoiseBed(
      difficulty: job.difficulty,
      audioSeed: job.audioSeed,
      result: result,
    );
  }

  void _complete(Completer<void> completer) {
    if (identical(_inFlight, completer)) {
      _inFlight = null;
      _inFlightIdentity = null;
      _inFlightAudioSeed = null;
    }
    if (!completer.isCompleted) {
      completer.complete();
    }
  }

  /// Drops the slot; an in-flight render is invalidated.
  void cancel() {
    _generation++;
    _prepared = null;
    _seedClaimed = false;
    final completer = _inFlight;
    _inFlight = null;
    _inFlightIdentity = null;
    _inFlightAudioSeed = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}

/// Test seam that intercepts the process-wide prewarmer before any render.
///
/// Lets the default idle warm-up path be asserted without starting a real
/// background render isolate.
@visibleForTesting
Future<void> Function(ResolvedDifficulty difficulty, int audioSeed)?
debugNoiseBedPrepareOverride;

/// Process-wide prewarmer shared by the app and the contest manager.
final NoiseBedPrewarmer noiseBedPrewarmer = NoiseBedPrewarmer();
