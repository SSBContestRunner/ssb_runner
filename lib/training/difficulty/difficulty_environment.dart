import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';

/// Non-adjacent QRM sources that sit in the same passband.
@immutable
class DifficultyQrm {
  const new({
    required this.beatWhistle,
    required this.cw,
    required this.rtty,
    required this.offsetSpeech,
  });

  final DifficultyEffect beatWhistle;
  final DifficultyEffect cw;
  final DifficultyEffect rtty;
  final DifficultyEffect offsetSpeech;

  DifficultyQrm copyWith({
    DifficultyEffect? beatWhistle,
    DifficultyEffect? cw,
    DifficultyEffect? rtty,
    DifficultyEffect? offsetSpeech,
  }) => DifficultyQrm(
    beatWhistle: beatWhistle ?? this.beatWhistle,
    cw: cw ?? this.cw,
    rtty: rtty ?? this.rtty,
    offsetSpeech: offsetSpeech ?? this.offsetSpeech,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyQrm &&
      (beatWhistle, cw, rtty, offsetSpeech) ==
          (other.beatWhistle, other.cw, other.rtty, other.offsetSpeech);

  @override
  int get hashCode => Object.hash(beatWhistle, cw, rtty, offsetSpeech);
}

/// Adjacent-channel station: the parent switch plus its two children.
///
/// [leak] and [splatter] only take effect while [station] is on; their own
/// remembered tiers are kept while they are off.
@immutable
class DifficultyAdjacent {
  const new({
    required this.station,
    required this.leak,
    required this.splatter,
  });

  final DifficultyEffect station;
  final DifficultyEffect leak;
  final DifficultyEffect splatter;

  DifficultyAdjacent copyWith({
    DifficultyEffect? station,
    DifficultyEffect? leak,
    DifficultyEffect? splatter,
  }) => DifficultyAdjacent(
    station: station ?? this.station,
    leak: leak ?? this.leak,
    splatter: splatter ?? this.splatter,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyAdjacent &&
      (station, leak, splatter) == (other.station, other.leak, other.splatter);

  @override
  int get hashCode => Object.hash(station, leak, splatter);
}

/// Radio-channel interference: ambient QRN plus the QRM block.
@immutable
class DifficultyEnvironment {
  const new({required this.qrn, required this.qrm, required this.adjacent});

  final DifficultyEffect qrn;
  final DifficultyQrm qrm;
  final DifficultyAdjacent adjacent;

  DifficultyEnvironment copyWith({
    DifficultyEffect? qrn,
    DifficultyQrm? qrm,
    DifficultyAdjacent? adjacent,
  }) => DifficultyEnvironment(
    qrn: qrn ?? this.qrn,
    qrm: qrm ?? this.qrm,
    adjacent: adjacent ?? this.adjacent,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyEnvironment &&
      (qrn, qrm, adjacent) == (other.qrn, other.qrm, other.adjacent);

  @override
  int get hashCode => Object.hash(qrn, qrm, adjacent);
}
