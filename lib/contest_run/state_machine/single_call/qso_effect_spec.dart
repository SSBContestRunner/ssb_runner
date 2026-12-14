part of 'qso_effect.dart';

/// Declarative description of one of our own transmissions.
///
/// The effect runner turns a spec into a single atomic PCM buffer, so a report
/// is never assembled from queued fragments.
sealed class MyAudioSpec;

class MyCq extends MyAudioSpec;

class MyAgn extends MyAudioSpec;

class MyNoCopy extends MyAudioSpec;

/// Our own callsign (F4).
class MyCall extends MyAudioSpec;

/// `BEFORE.mp3` (F6).
class MyBefore extends MyAudioSpec;

/// The callsign the operator copied (F5).
class MyHisCall extends MyAudioSpec {
  new({required this.call});

  final String call;
}

/// `<call> + 59 + <myExchange>`: a full report addressed to [call].
class MyCallAndExchange extends MyAudioSpec {
  new({required this.call, required this.myExchange});

  final String call;
  final String myExchange;
}

/// `59 + <myExchange>`: our report when the callsign is already agreed.
class MyExchangeOnly extends MyAudioSpec {
  new({required this.myExchange});

  final String myExchange;
}

/// Sign-off: an optional corrected callsign followed by `TU QRZ`.
class MyTu extends MyAudioSpec {
  new({this.correctedCall});

  final String? correctedCall;
}
