import 'dart:typed_data';

import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/contest_run/new/contest_rendered_voice.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Renders the incoming clips that pair a signal report with an exchange.
class ContestExchangeVoice {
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

  /// Renders [playType], or null when it is not an exchange phrase.
  Future<RenderedVoice?>? render(
    AudioPlayType playType,
    String targetCall, {
    String? accentDirOverride,
  }) => switch (playType) {
    PlayExchange() => _renderExchange(playType, targetCall, accentDirOverride),
    PlayCallExchange() => _renderCallExchange(
      playType,
      targetCall,
      accentDirOverride,
    ),
    PlayNrRequest() => _renderNrRequest(
      targetCall,
      includeMyCall: playType.includeMyCall,
    ),
    PlayReplyToMyCall() => _renderReply(
      playType.exchange,
      targetCall,
      accentDirOverride,
    ),
    _ => null,
  };

  Future<RenderedVoice?> _renderExchange(
    PlayExchange playType,
    String targetCall,
    String? accentDirOverride,
  ) async {
    final assetDir = _accentFor(
      isMe: playType.isMe,
      speaker: targetCall,
      accentDirOverride: accentDirOverride,
    );
    return RenderedVoice(
      pcm: await _concat([
        _phraseClip(assetDir, obtainRstAudioFileName(isMe: playType.isMe)),
        _exchangeClip(assetDir, playType.exchangeToPlay),
      ]),
      isMyAudio: playType.isMe,
    );
  }

  Future<RenderedVoice?> _renderCallExchange(
    PlayCallExchange playType,
    String targetCall,
    String? accentDirOverride,
  ) async {
    final assetDir = _accentFor(
      isMe: playType.isMe,
      speaker: targetCall,
      accentDirOverride: accentDirOverride,
    );
    return RenderedVoice(
      pcm: await _concat([
        _callsignClip(assetDir, playType.call),
        _phraseClip(
          assetDir,
          obtainRstAudioFileName(isMe: playType.isMe, isCallsignCorrect: false),
        ),
        _exchangeClip(assetDir, playType.exchangeToPlay),
      ]),
      isMyAudio: playType.isMe,
    );
  }

  /// He asks for our serial, with or without our callsign in front of it.
  ///
  /// Played with the caller's accent, so it is remote audio even though the
  /// callsign inside it is ours.
  Future<RenderedVoice?> _renderNrRequest(
    String targetCall, {
    required bool includeMyCall,
  }) async {
    final assetDir = _accentFor(isMe: false, speaker: targetCall);
    return RenderedVoice(
      pcm: await _concat([
        if (includeMyCall) _callsignClip(assetDir, settings.stationCallsign),
        _phraseClip(assetDir, 'NR.mp3'),
      ]),
    );
  }

  /// He replies with our callsign and his serial.
  Future<RenderedVoice?> _renderReply(
    String exchange,
    String targetCall,
    String? accentDirOverride,
  ) async {
    final assetDir = _accentFor(
      isMe: false,
      speaker: targetCall,
      accentDirOverride: accentDirOverride,
    );
    return RenderedVoice(
      pcm: await _concat([
        _callsignClip(assetDir, settings.stationCallsign),
        _phraseClip(
          assetDir,
          obtainRstAudioFileName(isMe: false, isCallsignCorrect: false),
        ),
        _exchangeClip(assetDir, exchange),
      ]),
    );
  }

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

  Future<Uint8List> _exchangeClip(String accentDir, String exchange) =>
      _callsignClip(accentDir, type.formatExchangeForAudio(exchange));

  Future<Uint8List> _phraseClip(String accentDir, String fileName) =>
      loader.loadAudio(accentDir, CommonPayload(fileName: fileName));

  Future<Uint8List> _concat(List<Future<Uint8List>> pieces) async =>
      await concatUint8List(await Future.wait(pieces));
}
