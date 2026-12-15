import 'dart:typed_data';

import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_exchange_voice.dart';
import 'package:ssb_runner/contest_run/new/contest_pileup_composer.dart';
import 'package:ssb_runner/contest_run/new/contest_rendered_voice.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Renders the incoming audio of one [AudioPlayType].
///
/// Rendering is separated from queueing: the caller decides whether the clip is
/// still wanted once it arrives, which is what makes a stopped transmission
/// unable to play over the next state.
class ContestRemoteVoice {
  new({
    required this.loader,
    required this.settings,
    required this.type,
    required this.accents,
  });

  final AudioLoader loader;
  final AppSettings settings;
  final ContestType type;
  final AccentResolver accents;

  late final ContestExchangeVoice _exchange = ContestExchangeVoice(
    loader: loader,
    settings: settings,
    type: type,
    accents: accents,
  );

  /// Accent this round resolved for [callsign].
  String accentFor(String callsign) => accents.resolveIncoming(callsign);

  /// Accent per caller of a pile-up, reusing the round's decisions.
  List<String> pileupAccentDirs(
    List<String> calls,
    Map<String, String> resolved,
  ) => <String>[for (final call in calls) resolved[call] ?? accentFor(call)];

  /// Renders the initial audio of [answer], exactly like live playback does.
  Future<RenderedVoice?> renderForAnswer(
    ContestAnswer answer, {
    required Map<String, String> pileupAccents,
  }) {
    if (answer.isSearchAndPounce) {
      return render(
        PlaySearchAndPounce(call: answer.callSign),
        answer.callSign,
      );
    }
    if (answer.pileupCallsigns.length > 1) {
      return render(
        PlayPileup(calls: answer.pileupCallsigns),
        answer.callSign,
        pileupAccents: pileupAccents,
      );
    }
    return render(PlayCall(callToPlay: answer.callSign), answer.callSign);
  }

  /// Renders [playType], or null when it has no audio at all.
  Future<RenderedVoice?> render(
    AudioPlayType playType,
    String targetCall, {
    String? accentDirOverride,
    Map<String, String> pileupAccents = const {},
  }) async =>
      await _station(
        playType,
        accentDirOverride: accentDirOverride,
        pileupAccents: pileupAccents,
      ) ??
      await _exchange.render(
        playType,
        targetCall,
        accentDirOverride: accentDirOverride,
      );

  /// The clips that belong to the station being worked.
  Future<RenderedVoice?>? _station(
    AudioPlayType playType, {
    String? accentDirOverride,
    Map<String, String> pileupAccents = const {},
  }) => switch (playType) {
    NoPlay() => null,
    PlayCall() => _renderCall(playType),
    PlayPileup() => _renderPileup(playType, pileupAccents),
    PlaySearchAndPounce() => _renderSearchAndPounce(playType),
    PlayReceivedTu() => _renderReceivedTu(),
    _ => null,
  };

  Future<RenderedVoice?> _renderCall(PlayCall playType) async => RenderedVoice(
    pcm: await _callsignClip(
      _accentFor(isMe: playType.isMe, speaker: playType.callToPlay),
      playType.callToPlay,
    ),
    isMyAudio: playType.isMe,
  );

  Future<RenderedVoice?> _renderPileup(
    PlayPileup playType,
    Map<String, String> pileupAccents,
  ) async {
    final pcm = await ContestPileupComposer(
      loader: loader,
      settings: settings,
    ).compose(playType.calls, pileupAccentDirs(playType.calls, pileupAccents));
    if (pcm == null) {
      return null;
    }
    // QSB was already applied per station; the player must not fade the whole
    // mix a second time.
    return RenderedVoice(pcm: pcm, isMix: true);
  }

  Future<RenderedVoice?> _renderSearchAndPounce(
    PlaySearchAndPounce playType,
  ) async => RenderedVoice(
    pcm: await _concat([
      _phraseClip(myAudioAccentDir, 'CQ.mp3'),
      _callsignClip(
        _accentFor(isMe: false, speaker: playType.call),
        playType.call,
      ),
    ]),
  );

  /// No received-TU clip exists, so the operator's own TU clip is reused as a
  /// received signal.
  Future<RenderedVoice?> _renderReceivedTu() async =>
      RenderedVoice(pcm: await _phraseClip(myAudioAccentDir, 'TU_QRZ.mp3'));

  /// Own audio never consults the DXCC table; a pinned accent and an already
  /// locked caller both resolve without a lookup.
  String _accentFor({
    required bool isMe,
    required String speaker,
    String? accentDirOverride,
  }) {
    if (isMe) {
      return myAudioAccentDir;
    }
    return accentDirOverride ?? accents.resolveIncoming(speaker);
  }

  Future<Uint8List> _callsignClip(String accentDir, String callsign) =>
      loader.loadAudio(
        accentDir,
        CallsignPayload(callsign: callsign, phonicType: settings.phonicType),
      );

  Future<Uint8List> _phraseClip(String accentDir, String fileName) =>
      loader.loadAudio(accentDir, CommonPayload(fileName: fileName));

  Future<Uint8List> _concat(List<Future<Uint8List>> pieces) async =>
      await concatUint8List(await Future.wait(pieces));
}
