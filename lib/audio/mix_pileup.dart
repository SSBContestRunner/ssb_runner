import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_frequency_shift.dart';

/// Peak ceiling for a pile-up mix: -1 dBFS.
///
/// The mix itself is linear; this is only a final peak guard so three loud
/// callers cannot hard-clip the output.
const double pileupPeakCeiling = 0.891;

/// One interferer in a pile-up.
///
/// Every station occupies its own frequency slot and arrives with its own gain
/// and delay, so the result sounds like several carriers inside one receiver
/// passband instead of one reverberant chorus.
class PileupInterferer {
  const PileupInterferer({
    required this.pcm,
    this.frequencyOffsetHz = 0,
    this.gain = 0.5,
    this.offsetSamples = 0,
  });

  final Uint8List pcm;

  /// Carrier offset in Hz; positive moves up in frequency.
  final double frequencyOffsetHz;

  /// Gain relative to the target caller.
  final double gain;

  /// Delay before this station starts, at the project's 24 kHz rate.
  final int offsetSamples;
}

/// Builds a pile-up by shifting each interferer in frequency and summing every
/// channel linearly in the float domain.
///
/// The target keeps [targetGain] instead of being divided by the caller count:
/// the point of pile-up training is to copy the target. `tanh` is no longer the
/// mixing law; if the sum would exceed [peakCeiling] the whole mix is scaled
/// down, which preserves the relative levels and avoids the compression a
/// soft limiter would add at normal levels.
Uint8List mixPileup(
  Uint8List target,
  List<PileupInterferer> interferers, {
  double targetGain = 1.0,
  double peakCeiling = pileupPeakCeiling,
}) {
  if (interferers.isEmpty) return target;

  final channels = <(Uint8List, double, int)>[
    (target, targetGain, 0),
    for (final interferer in interferers)
      (
        interferer.frequencyOffsetHz == 0
            ? interferer.pcm
            : frequencyShiftPcm(
                interferer.pcm,
                shiftHz: interferer.frequencyOffsetHz,
              ),
        interferer.gain,
        max(0, interferer.offsetSamples),
      ),
  ];

  var lengthSamples = 0;
  for (final channel in channels) {
    final end = channel.$1.length ~/ 2 + channel.$3;
    if (end > lengthSamples) lengthSamples = end;
  }
  if (lengthSamples == 0) return Uint8List(0);

  final accumulator = Float64List(lengthSamples);
  for (final channel in channels) {
    final pcm = channel.$1;
    final gain = channel.$2;
    final offset = channel.$3;
    final data = ByteData.sublistView(pcm);
    final samples = pcm.length ~/ 2;
    for (var sample = 0; sample < samples; sample++) {
      accumulator[offset + sample] +=
          data.getInt16(sample * 2, Endian.little) / 32768.0 * gain;
    }
  }

  var peak = 0.0;
  for (final value in accumulator) {
    final magnitude = value.abs();
    if (magnitude > peak) peak = magnitude;
  }
  final scale = peak > peakCeiling ? peakCeiling / peak : 1.0;

  final bytes = Uint8List(lengthSamples * 2);
  final data = ByteData.sublistView(bytes);
  for (var sample = 0; sample < lengthSamples; sample++) {
    final value = (accumulator[sample] * scale * 32767).round().clamp(
      -32768,
      32767,
    );
    data.setInt16(sample * 2, value, Endian.little);
  }
  return bytes;
}
