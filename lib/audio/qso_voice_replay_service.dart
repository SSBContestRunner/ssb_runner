import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

/// One replayed clip: the text to speak and the phonic directories that were
/// captured for it during the run.
class QsoVoiceReplayClip {
  const new({required this.text, required this.phonicDirs});

  /// Text spelled out by [phonicDirs] (a callsign or the spoken exchange).
  final String text;

  /// Per-character phonic directories captured during the run.
  final List<String> phonicDirs;
}

/// Everything needed to reproduce one logged QSO: the callsign clip, the
/// spoken exchange and the accent/pronunciation mode.
class QsoVoiceReplayRequest {
  const new({
    required this.accentDir,
    required this.phonicType,
    required this.call,
    required this.exchange,
  });

  final String accentDir;
  final PhonicType phonicType;
  final QsoVoiceReplayClip call;
  final QsoVoiceReplayClip exchange;
}

/// A request plus which pieces should be synthesized.
class QsoVoiceReplayPlan {
  const new({required this.request, this.content = ReplayContent.both});

  final QsoVoiceReplayRequest request;
  final ReplayContent content;
}

/// Builds and plays the QSO voice replay.
///
/// The replay shares the contest [AudioPlayer] so it keeps the same noise bed
/// and QSB chain. It is only used while the session is idle (D-03), and the
/// contest pause chain is untouched: starting a training run replaces this
/// profile and resets the stream.
class QsoVoiceReplayService {
  new({
    required this._audioLoader,
    required this._audioPlayer,
    required this._appSettings,
    NoiseBedPrewarmer? bedPrewarmer,
  }) : _prewarmer = bedPrewarmer ?? noiseBedPrewarmer;

  final AudioLoader _audioLoader;
  final AudioPlayer _audioPlayer;
  final AppSettings _appSettings;
  final NoiseBedPrewarmer _prewarmer;

  bool _prepared = false;

  bool get isPlaying => _audioPlayer.isPlaying();

  /// Completes when the player has finished the replay (event driven).
  Future<void> waitUntilIdle() => _audioPlayer.waitUntilIdle();

  /// Uploads the stand-by floor before a click when the engine is usable.
  void preArmNoiseBed() => _audioPlayer.preArmPreparedNoiseBed();

  /// Callsign → `59` → serial, with the RST fallback chain of D-04.
  ///
  /// An empty call clip yields only `59` + exchange; an empty exchange clip
  /// yields only the callsign, so the same API serves every replay content.
  Future<Uint8List> compose(QsoVoiceReplayRequest request) async {
    final pieces = <Future<Uint8List>>[];
    final hasCall =
        request.call.text.isNotEmpty && request.call.phonicDirs.isNotEmpty;
    final hasExchange =
        request.exchange.text.isNotEmpty &&
        request.exchange.phonicDirs.isNotEmpty;
    if (hasCall) {
      pieces.add(
        _audioLoader.loadCallsignWithDirs(
          request.accentDir,
          request.call.text,
          request.call.phonicDirs,
        ),
      );
    }
    if (hasExchange) {
      pieces
        ..add(_audioLoader.loadReplayRstAudio(request.accentDir))
        ..add(
          _audioLoader.loadCallsignWithDirs(
            request.accentDir,
            request.exchange.text,
            request.exchange.phonicDirs,
          ),
        );
    }
    return concatUint8ListSync(await Future.wait(pieces));
  }

  /// Installs the replay audio environment (noise bed + QSB, volume from the
  /// settings) and starts the shared player.
  void prepare() {
    if (_prepared) {
      return;
    }
    final difficulty = resolveSelectionDifficulty(
      _appSettings.difficultySelection,
      TrainingMode.run.id,
    );
    // Reuse the floor the idle prewarmer already rendered for this difficulty.
    // Read-only: the replay never claims the seed reserved for the next run.
    final prepared = _prewarmer.preparedForDifficulty(difficulty);
    _audioPlayer.setLatencyOrigin(DateTime.now());
    _audioPlayer.setTrainingProfile(
      AudioTrainingProfile.resolved(
        resolved: difficulty,
        seeds: TrainingSeeds(
          questionSeed: 0,
          audioSeed: prepared?.audioSeed ?? 0,
        ),
        volume: _appSettings.audioVolume,
      ),
    );
    unawaited(_audioPlayer.startPlay());
    _prepared = true;
  }

  void play(Uint8List pcm) {
    _audioPlayer.addAudioData(pcm, isResetCurrentStream: true);
  }

  void interrupt() {
    _audioPlayer.resetStream();
  }

  /// Forgets the replay environment without touching the player. Used when a
  /// contest starts while a replay is preparing; the contest owns the player
  /// from then on.
  void abandon() {
    _prepared = false;
  }

  /// Tears the replay environment down. Safe to call more than once.
  void finish() {
    if (!_prepared) {
      return;
    }
    _prepared = false;
    _audioPlayer
      ..setTrainingProfile(null)
      ..stopPlay();
  }
}
