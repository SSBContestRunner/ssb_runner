import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_audio_adapter.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_audio_voice.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_runtime_ports.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Builds the production ranked audio port from the app's shared audio stack.
///
/// The ranked flow plays `PlayCallExchange` (callsign plus serial) once per
/// served question, using the same reader, accent resolver, noise profile and
/// audio player as practice runs.
RankedAudioPort createLeaderboardAudioPort({
  required AudioLoader loader,
  required AudioPlayer player,
  required AppSettings settings,
  required DxccManager dxcc,
}) {
  final voice = LeaderboardAudioVoice(loader, settings, dxcc);
  final profile = AudioTrainingProfile(
    difficulty: TrainingDifficulty.standard,
    seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 0),
    volume: settings.audioVolume,
  );
  return LeaderboardAudioAdapter(player, voice.render, profile);
}
