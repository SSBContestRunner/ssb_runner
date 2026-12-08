import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Everything needed to reproduce one logged QSO: the correct callsign, the
/// serial and the per-character phonic directories captured during the run.
class QsoVoiceReplayRequest {
  const QsoVoiceReplayRequest({
    required this.callsign,
    required this.exchangeAudioText,
    required this.accentDir,
    required this.phonicType,
    required this.callPhonicDirs,
    required this.exchangePhonicDirs,
  });

  final String callsign;
  final String exchangeAudioText;
  final String accentDir;
  final PhonicType phonicType;
  final List<String> callPhonicDirs;
  final List<String> exchangePhonicDirs;
}

/// Builds and plays the QSO voice replay.
///
/// The replay shares the contest [AudioPlayer] so it keeps the same noise bed
/// and QSB chain. It is only used while the session is idle (D-03), and the
/// contest pause chain is untouched: starting a training run replaces this
/// profile and resets the stream.
class QsoVoiceReplayService {
  QsoVoiceReplayService({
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
  Future<Uint8List> compose(QsoVoiceReplayRequest request) async {
    final pieces = await Future.wait(<Future<Uint8List>>[
      _audioLoader.loadCallsignWithDirs(
        request.accentDir,
        request.callsign,
        request.callPhonicDirs,
      ),
      _audioLoader.loadReplayRstAudio(request.accentDir),
      _audioLoader.loadCallsignWithDirs(
        request.accentDir,
        request.exchangeAudioText,
        request.exchangePhonicDirs,
      ),
    ]);

    return concatUint8ListSync(pieces);
  }

  /// Installs the replay audio environment (noise bed + QSB, volume from the
  /// settings) and starts the shared player.
  void prepare() {
    if (_prepared) {
      return;
    }
    final difficulty = _appSettings.difficulty;
    // Reuse the floor the idle prewarmer already rendered for this difficulty.
    // Read-only: the replay never claims the seed reserved for the next run.
    final prepared = _prewarmer.preparedForDifficulty(difficulty);
    _audioPlayer.setLatencyOrigin(DateTime.now());
    _audioPlayer.setTrainingProfile(
      AudioTrainingProfile.fromDifficulty(
        difficulty: difficulty,
        volume: _appSettings.audioVolume,
        questionSeed: 0,
        audioSeed: prepared?.audioSeed ?? 0,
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
    _audioPlayer.setTrainingProfile(null);
    _audioPlayer.stopPlay();
  }
}
