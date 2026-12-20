import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';

/// Incoming-voice controls: caller speed and compressor drive.
@immutable
class DifficultyVoice {
  const new({required this.speedPercent, required this.compression});

  /// Caller speaking rate as a percentage of the recorded voice (80–130).
  final int speedPercent;

  /// Always-on compressor drive tier.
  final DifficultyTier compression;

  DifficultyVoice copyWith({int? speedPercent, DifficultyTier? compression}) =>
      DifficultyVoice(
        speedPercent: speedPercent ?? this.speedPercent,
        compression: compression ?? this.compression,
      );

  @override
  bool operator ==(Object other) =>
      other is DifficultyVoice &&
      other.speedPercent == speedPercent &&
      other.compression == compression;

  @override
  int get hashCode => Object.hash(speedPercent, compression);
}

/// Background-noise controls: target SNR and the two independent sources.
@immutable
class DifficultyNoise {
  const new({
    required this.targetSnrDb,
    required this.receiverHiss,
    required this.inSignalNoise,
  });

  /// Base target SNR of the signal against the total noise (0–30 dB).
  final int targetSnrDb;

  /// Whether the calibrated white-noise bed is mixed in.
  final bool receiverHiss;

  /// Whether the in-signal noise (clip noise) is mixed in.
  final bool inSignalNoise;

  DifficultyNoise copyWith({
    int? targetSnrDb,
    bool? receiverHiss,
    bool? inSignalNoise,
  }) => DifficultyNoise(
    targetSnrDb: targetSnrDb ?? this.targetSnrDb,
    receiverHiss: receiverHiss ?? this.receiverHiss,
    inSignalNoise: inSignalNoise ?? this.inSignalNoise,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyNoise &&
      other.targetSnrDb == targetSnrDb &&
      other.receiverHiss == receiverHiss &&
      other.inSignalNoise == inSignalNoise;

  @override
  int get hashCode => Object.hash(targetSnrDb, receiverHiss, inSignalNoise);
}

/// Signal-path effects that change the incoming callsign itself.
@immutable
class DifficultySignal {
  const new({
    required this.qsb,
    required this.carrierOffset,
    required this.signalVariation,
  });

  final DifficultyEffect qsb;
  final DifficultyEffect carrierOffset;
  final DifficultyEffect signalVariation;

  DifficultySignal copyWith({
    DifficultyEffect? qsb,
    DifficultyEffect? carrierOffset,
    DifficultyEffect? signalVariation,
  }) => DifficultySignal(
    qsb: qsb ?? this.qsb,
    carrierOffset: carrierOffset ?? this.carrierOffset,
    signalVariation: signalVariation ?? this.signalVariation,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultySignal &&
      (qsb, carrierOffset, signalVariation) ==
          (other.qsb, other.carrierOffset, other.signalVariation);

  @override
  int get hashCode => Object.hash(qsb, carrierOffset, signalVariation);
}

/// Everything that shapes the incoming voice before interference is added.
@immutable
class DifficultyIncoming {
  const new({
    required this.voice,
    required this.noise,
    required this.signal,
    required this.stageHints,
  });

  final DifficultyVoice voice;
  final DifficultyNoise noise;
  final DifficultySignal signal;

  /// Whether the optional per-stage operator hints are shown.
  final bool stageHints;

  DifficultyIncoming copyWith({
    DifficultyVoice? voice,
    DifficultyNoise? noise,
    DifficultySignal? signal,
    bool? stageHints,
  }) => DifficultyIncoming(
    voice: voice ?? this.voice,
    noise: noise ?? this.noise,
    signal: signal ?? this.signal,
    stageHints: stageHints ?? this.stageHints,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyIncoming &&
      (voice, noise, signal, stageHints) ==
          (other.voice, other.noise, other.signal, other.stageHints);

  @override
  int get hashCode => Object.hash(voice, noise, signal, stageHints);
}
