import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Builds the operator's own transmission out of the shipped voice clips.
class ContestMyAudioComposer {
  const new({required this.loader, required this.settings});

  final AudioLoader loader;
  final AppSettings settings;

  /// The PCM of [spec]; every variant is a short sequence of clips.
  Future<Uint8List> compose(MyAudioSpec spec) => switch (spec) {
    MyCq() => _concat([_phrase('CQ.mp3'), _call(settings.stationCallsign)]),
    MyAgn() => _phrase('AGN.mp3'),
    MyNoCopy() => _phrase('NO_COPY.mp3'),
    MyBefore() => _phrase('BEFORE.mp3'),
    // Both variants send exactly one callsign: ours for [MyCall], the copy the
    // operator is repeating back for [MyHisCall].
    MyCall() || MyHisCall() => _call(_sentCall(spec)),
    MyCallAndExchange(:final call, :final myExchange) => _concat([
      _call(call),
      _phrase('EXCH.mp3'),
      _call(myExchange),
    ]),
    MyExchangeOnly(:final myExchange) => _concat([
      _phrase('EXCH.mp3'),
      _call(myExchange),
    ]),
    MyTu(:final correctedCall) => _concat([
      if (correctedCall != null) _call(correctedCall),
      _phrase('TU_QRZ.mp3'),
    ]),
  };

  /// The callsign [spec] transmits: ours, or the one being repeated back.
  String _sentCall(MyAudioSpec spec) =>
      spec is MyHisCall ? spec.call : settings.stationCallsign;

  Future<Uint8List> _phrase(String fileName) =>
      loader.loadAudio(myAudioAccentDir, CommonPayload(fileName: fileName));

  Future<Uint8List> _call(String callsign) => loader.loadAudio(
    myAudioAccentDir,
    CallsignPayload(callsign: callsign, phonicType: settings.phonicType),
  );

  Future<Uint8List> _concat(List<Future<Uint8List>> pieces) async =>
      await concatUint8List(await Future.wait(pieces));
}
