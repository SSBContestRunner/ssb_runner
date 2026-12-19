import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/contest_run/new/contest_rendered_voice.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_runtime_ports.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Plays ranked questions through the existing training audio player.
///
/// It reuses the app's audio environment, accent resolution and rendering
/// stack, but owns no pause/correct/replay controls: each serve plays once.
/// The production composition supplies a closure that drives the existing
/// `ContestRemoteVoice` with `PlayCallExchange`; tests inject a fake.
class LeaderboardAudioAdapter implements RankedAudioPort {
  new(this._player, this._renderer, this._profile);

  final AudioPlayer _player;
  final Future<RenderedVoice?> Function({
    required String callsign,
    required String exchange,
  })
  _renderer;
  final AudioTrainingProfile _profile;

  @override
  Future<void> playQuestion({
    required String callsign,
    required String exchange,
  }) async {
    final rendered = await _renderer(callsign: callsign, exchange: exchange);
    if (rendered == null || rendered.pcm.isEmpty) return;
    if (!_player.isStarted) {
      _player.setTrainingProfile(_profile);
      await _player.startPlay();
    }
    _player.addAudioData(
      rendered.pcm,
      isResetCurrentStream: true,
      clip: rendered.clip,
    );
  }

  @override
  Future<void> stop() async {
    _player
      ..clearPreparedAudio()
      ..stopPlay()
      ..setTrainingProfile(null);
  }
}
