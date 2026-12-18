import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// One rendered receiver floor held ready for the next run.
class PreparedNoiseBed {
  const new({
    required this.difficulty,
    required this.audioSeed,
    required this.pcm,
    required this.rms,
    required this.offMainThread,
  });

  final TrainingDifficulty difficulty;
  final int audioSeed;
  final Uint8List pcm;
  final double rms;
  final bool offMainThread;

  bool matches(TrainingDifficulty difficulty, int audioSeed) =>
      this.difficulty == difficulty && this.audioSeed == audioSeed;
}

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
  TrainingDifficulty? _inFlightDifficulty;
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
  PreparedNoiseBed? preparedFor(TrainingDifficulty difficulty, int audioSeed) {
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
  PreparedNoiseBed? preparedForDifficulty(TrainingDifficulty difficulty) {
    final prepared = _prepared;
    if (prepared == null ||
        prepared.difficulty != difficulty ||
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
  int? claimAudioSeed(TrainingDifficulty difficulty) {
    final prepared = _prepared;
    if (prepared == null || prepared.difficulty != difficulty || _seedClaimed) {
      return null;
    }
    _seedClaimed = true;
    return prepared.audioSeed;
  }

  /// Renders and stores the bed for [difficulty] / [audioSeed].
  ///
  /// A repeated request for the current slot is a no-op. A newer request
  /// supersedes an in-flight render; the stale result is discarded.
  Future<void> prepare({
    required TrainingDifficulty difficulty,
    required int audioSeed,
    bool Function()? isAudioActive,
  }) {
    final current = _prepared;
    if (current != null &&
        current.matches(difficulty, audioSeed) &&
        current.pcm.isNotEmpty) {
      return Future<void>.value();
    }
    final existing = _inFlight;
    if (existing != null &&
        _inFlightDifficulty == difficulty &&
        _inFlightAudioSeed == audioSeed) {
      return existing.future;
    }

    final generation = ++_generation;
    final completer = Completer<void>();
    final previous = _inFlight;
    _inFlight = completer;
    _inFlightDifficulty = difficulty;
    _inFlightAudioSeed = audioSeed;
    _seedClaimed = false;
    if (previous != null && !previous.isCompleted) {
      previous.complete();
    }

    unawaited(() async {
      try {
        final profile = AudioTrainingProfile.fromDifficulty(
          difficulty: difficulty,
          volume: 1,
          questionSeed: audioSeed,
          audioSeed: audioSeed,
        );
        final config = SsbChannelSession.simConfigFor(profile);
        final result = await _renderer.render(
          config,
          SsbChannelSession.defaultBedDuration,
          isAudioActive: isAudioActive,
        );
        if (generation != _generation) {
          return;
        }
        final prepared = PreparedNoiseBed(
          difficulty: difficulty,
          audioSeed: audioSeed,
          pcm: result.pcm,
          rms: result.rms,
          offMainThread: result.offMainThread,
        );
        _prepared = prepared;
        onPrepared?.call(prepared);
      } on Object catch (_) {
        // Prewarming is opportunistic: a failure just leaves the slot empty
        // and the player's sync gate handles the cold path.
      } finally {
        if (identical(_inFlight, completer)) {
          _inFlight = null;
          _inFlightDifficulty = null;
          _inFlightAudioSeed = null;
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    }());
    return completer.future;
  }

  /// Drops the slot; an in-flight render is invalidated.
  void cancel() {
    _generation++;
    _prepared = null;
    _seedClaimed = false;
    final completer = _inFlight;
    _inFlight = null;
    _inFlightDifficulty = null;
    _inFlightAudioSeed = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}

/// Process-wide prewarmer shared by the app and the contest manager.
final NoiseBedPrewarmer noiseBedPrewarmer = NoiseBedPrewarmer();
