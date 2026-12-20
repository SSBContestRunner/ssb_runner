import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_pileup_composer.dart';
import 'package:ssb_runner/contest_run/new/contest_remote_voice.dart';
import 'package:ssb_runner/contest_run/new/contest_rendered_voice.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Renders one ranked question (callsign plus serial) with the shared voice
/// stack: CQ-WPX numeric exchange, DXCC accent auto-selection and the standard
/// 30-minute profile.
class LeaderboardAudioVoice {
  new(this._loader, this._settings, this._dxcc);

  final AudioLoader _loader;
  final AppSettings _settings;
  final DxccManager _dxcc;

  late final AccentResolver _accents = AccentResolver(
    policy: AccentPolicy(_settings.incomingAccent),
    lookupDxccId: _dxcc.findCallsignDxccId,
  );

  late final ContestRemoteVoice _voice = ContestRemoteVoice(
    pileup: ContestPileupComposer(
      loader: _loader,
      settings: _settings,
      difficulty: TrainingDifficulty.standard.resolve(TrainingMode.pileup),
    ),
    type: ContestRegistry.byId('CQ-WPX').create(
      stationCallsign: _settings.stationCallsign,
      dxccManager: _dxcc,
      stationExchange: _settings.stationExchangeConfig('CQ-WPX'),
    ),
    accents: _accents,
  );

  Future<RenderedVoice?> render({
    required String callsign,
    required String exchange,
  }) => _voice.render(
    PlayCallExchange(call: callsign, exchange: exchange, isMe: false),
    callsign,
  );
}
