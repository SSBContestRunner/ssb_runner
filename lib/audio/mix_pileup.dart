import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';

/// Peak ceiling for a pile-up mix: -1 dBFS.
///
/// The mix itself is linear; this is only a final peak guard so several loud
/// callers cannot hard-clip the output.
const double pileupPeakCeiling = 0.891;

/// Fade applied to each station's first and last samples, in milliseconds.
///
/// Every caller starts and stops inside the receiver passband, so a hard edge
/// would click; the fade is short enough not to eat a copyable syllable.
const int pileupFadeMs = 15;

/// One interferer in a pile-up.
///
/// Every station occupies its own frequency slot and arrives with its own gain,
/// speech rate and delay, so the result sounds like several carriers inside one
/// receiver passband instead of one reverberant chorus.
class PileupInterferer {
  const PileupInterferer({
    required this.pcm,
    this.frequencyOffsetHz = 0,
    this.gain = 0.5,
    this.offsetSamples = 0,
    this.speechRate = 1.0,
  });

  final Uint8List pcm;

  /// Carrier offset in Hz; positive moves up in frequency.
  final double frequencyOffsetHz;

  /// Gain relative to the target caller.
  final double gain;

  /// Delay before this station starts, at the project's 24 kHz rate.
  final int offsetSamples;

  /// Relative speech rate for this station (1.0 = unchanged).
  ///
  /// A few percent of rate spread moves both pitch and rhythm, which is the
  /// strongest separation cue after time and level when all stations share the
  /// same accent.
  final double speechRate;
}

/// Builds a pile-up by shifting each interferer in frequency and summing every
/// channel linearly in the float domain.
///
/// The target keeps [targetGain] instead of being divided by the caller count:
/// the point of pile-up training is to copy the target. Each channel gets a
/// short fade at its edges, and the sum is protected by a look-ahead peak
/// limiter instead of the old whole-buffer scale-down. A global scale would
/// lower the target together with the interferers every time two peaks
/// coincided, which is exactly what used to push the competitors under the
/// noise floor.
Uint8List mixPileup(
  Uint8List target,
  List<PileupInterferer> interferers, {
  double targetGain = 1.0,
  double targetSpeechRate = 1.0,
  double peakCeiling = pileupPeakCeiling,
  int sampleRate = 24000,
  int fadeMs = pileupFadeMs,
}) {
  if (interferers.isEmpty) return target;

  final channels = <_MixChannel>[
    _MixChannel(
      pcm: targetSpeechRate == 1.0
          ? target
          : resamplePcmLinear(target, targetSpeechRate),
      gain: targetGain,
      offsetSamples: 0,
    ),
    for (final interferer in interferers)
      _MixChannel(
        pcm: _prepareInterferer(interferer),
        gain: interferer.gain,
        offsetSamples: max(0, interferer.offsetSamples),
      ),
  ];

  var lengthSamples = 0;
  for (final channel in channels) {
    final end = channel.pcm.length ~/ 2 + channel.offsetSamples;
    if (end > lengthSamples) lengthSamples = end;
  }
  if (lengthSamples == 0) return Uint8List(0);

  final accumulator = Float64List(lengthSamples);
  final fadeSamples = max(1, sampleRate * fadeMs ~/ 1000);

  for (final channel in channels) {
    final pcm = channel.pcm;
    final data = ByteData.sublistView(pcm);
    final samples = pcm.length ~/ 2;
    if (samples == 0) continue;
    final offset = channel.offsetSamples;
    final edge = min(fadeSamples, samples ~/ 2);
    for (var sample = 0; sample < samples; sample++) {
      var envelope = 1.0;
      if (sample < edge) {
        envelope = 0.5 - 0.5 * cos(pi * sample / edge);
      } else if (sample >= samples - edge) {
        envelope = 0.5 - 0.5 * cos(pi * (samples - sample) / edge);
      }
      accumulator[offset + sample] +=
          data.getInt16(sample * 2, Endian.little) /
          32768.0 *
          channel.gain *
          envelope;
    }
  }

  _limitPeaks(accumulator, peakCeiling, sampleRate);

  final bytes = Uint8List(lengthSamples * 2);
  final data = ByteData.sublistView(bytes);
  for (var sample = 0; sample < lengthSamples; sample++) {
    final value = (accumulator[sample] * 32767).round().clamp(-32768, 32767);
    data.setInt16(sample * 2, value, Endian.little);
  }
  return bytes;
}

Uint8List _prepareInterferer(PileupInterferer interferer) {
  var pcm = interferer.speechRate == 1.0
      ? interferer.pcm
      : resamplePcmLinear(interferer.pcm, interferer.speechRate);
  if (interferer.frequencyOffsetHz != 0) {
    pcm = frequencyShiftPcm(pcm, shiftHz: interferer.frequencyOffsetHz);
  }
  return pcm;
}

/// Look-ahead peak limiter.
///
/// Only peaks above [ceiling] are attenuated. The gain reduction is derived
/// from the minimum gain needed over the next few milliseconds, so it starts
/// before the peak instead of clipping it, and it releases slowly to avoid
/// pumping. Unlike a whole-buffer scale this leaves the average level — and
/// therefore the target's RMS — almost untouched.
void _limitPeaks(Float64List samples, double ceiling, int sampleRate) {
  final count = samples.length;
  if (count == 0) return;

  final desiredGain = Float64List(count);
  var needsLimiting = false;
  for (var index = 0; index < count; index++) {
    final magnitude = samples[index].abs();
    if (magnitude > ceiling) {
      desiredGain[index] = ceiling / magnitude;
      needsLimiting = true;
    } else {
      desiredGain[index] = 1.0;
    }
  }
  if (!needsLimiting) return;

  // Sliding-window minimum over [index, index + lookAhead], so gain reduction
  // is already in place when a peak arrives.
  final lookAhead = max(1, sampleRate * 5 ~/ 1000);
  final windowGain = Float64List(count);
  final deque = Int32List(count);
  var head = 0;
  var tail = 0;
  for (var index = count - 1; index >= 0; index--) {
    while (head < tail && deque[head] > index + lookAhead) {
      head++;
    }
    final gain = desiredGain[index];
    while (tail > head && desiredGain[deque[tail - 1]] >= gain) {
      tail--;
    }
    deque[tail++] = index;
    windowGain[index] = desiredGain[deque[head]];
  }

  final release = exp(-1 / (0.2 * sampleRate));
  var gain = 1.0;
  for (var index = 0; index < count; index++) {
    final target = windowGain[index];
    if (target < gain) {
      // Attack immediately: never let a peak through.
      gain = target;
    } else {
      // Release slowly toward the allowed gain, but never above it.
      gain = target + (gain - target) * release;
    }
    samples[index] *= gain;
  }
}

class _MixChannel {
  const _MixChannel({
    required this.pcm,
    required this.gain,
    required this.offsetSamples,
  });

  final Uint8List pcm;
  final double gain;
  final int offsetSamples;
}
