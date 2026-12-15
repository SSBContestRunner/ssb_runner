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

/// Sample rate every pile-up clip is rendered at.
const int pileupSampleRate = 24000;

/// Where one interferer sits in the receiver passband and when it arrives.
class PileupSlot {
  const new({this.frequencyOffsetHz = 0, this.offsetSamples = 0});

  /// Carrier offset in Hz; positive moves up in frequency.
  final double frequencyOffsetHz;

  /// Delay before this station starts, at [pileupSampleRate].
  final int offsetSamples;
}

/// One interferer in a pile-up.
///
/// Every station occupies its own frequency slot and arrives with its own gain,
/// speech rate and delay, so the result sounds like several carriers inside one
/// receiver passband instead of one reverberant chorus.
class PileupInterferer {
  const new({
    required this.pcm,
    this.slot = const PileupSlot(),
    this.gain = 0.5,
    this.speechRate = 1.0,
  });

  final Uint8List pcm;

  /// Carrier offset and start delay of this station.
  final PileupSlot slot;

  /// Gain relative to the target caller.
  final double gain;

  /// Relative speech rate for this station (1.0 = unchanged).
  ///
  /// A few percent of rate spread moves both pitch and rhythm, which is the
  /// strongest separation cue after time and level when all stations share the
  /// same accent.
  final double speechRate;
}

/// Mix-level controls of [mixPileup].
class PileupMixOptions {
  const new({
    this.targetGain = 1.0,
    this.targetSpeechRate = 1.0,
    this.peakCeiling = pileupPeakCeiling,
  });

  /// Gain kept by the target caller.
  final double targetGain;

  /// Playback rate applied to the target caller.
  final double targetSpeechRate;

  /// Peak ceiling of the final look-ahead limiter.
  final double peakCeiling;
}

/// Builds a pile-up by shifting each interferer in frequency and summing every
/// channel linearly in the float domain.
///
/// The target keeps its own gain instead of being divided by the caller count:
/// the point of pile-up training is to copy the target. Each channel gets a
/// short fade at its edges, and the sum is protected by a look-ahead peak
/// limiter instead of the old whole-buffer scale-down. A global scale would
/// lower the target together with the interferers every time two peaks
/// coincided, which is exactly what used to push the competitors under the
/// noise floor.
Uint8List mixPileup(
  Uint8List target,
  List<PileupInterferer> interferers, {
  PileupMixOptions options = const PileupMixOptions(),
}) {
  if (interferers.isEmpty) return target;

  final channels = <_MixChannel>[
    _MixChannel(
      pcm: options.targetSpeechRate == 1.0
          ? target
          : resamplePcmLinear(target, options.targetSpeechRate),
      gain: options.targetGain,
      offsetSamples: 0,
    ),
    for (final interferer in interferers)
      _MixChannel(
        pcm: _prepareInterferer(interferer),
        gain: interferer.gain,
        offsetSamples: max(0, interferer.slot.offsetSamples),
      ),
  ];

  final lengthSamples = _longestChannel(channels);
  if (lengthSamples == 0) return Uint8List(0);

  final accumulator = Float64List(lengthSamples);
  final fadeSamples = max(1, pileupSampleRate * pileupFadeMs ~/ 1000);
  for (final channel in channels) {
    _accumulate(accumulator, channel, fadeSamples);
  }

  _limitPeaks(accumulator, options.peakCeiling, pileupSampleRate);
  return _toPcm16(accumulator);
}

Uint8List _prepareInterferer(PileupInterferer interferer) {
  var pcm = interferer.speechRate == 1.0
      ? interferer.pcm
      : resamplePcmLinear(interferer.pcm, interferer.speechRate);
  if (interferer.slot.frequencyOffsetHz != 0) {
    pcm = frequencyShiftPcm(pcm, shiftHz: interferer.slot.frequencyOffsetHz);
  }
  return pcm;
}

int _longestChannel(List<_MixChannel> channels) {
  var length = 0;
  for (final channel in channels) {
    final end = channel.pcm.length ~/ 2 + channel.offsetSamples;
    if (end > length) length = end;
  }
  return length;
}

void _accumulate(
  Float64List accumulator,
  _MixChannel channel,
  int fadeSamples,
) {
  final pcm = channel.pcm;
  final samples = pcm.length ~/ 2;
  if (samples == 0) return;
  final data = ByteData.sublistView(pcm);
  final offset = channel.offsetSamples;
  final edge = min(fadeSamples, samples ~/ 2);
  for (var sample = 0; sample < samples; sample++) {
    final envelope = _edgeEnvelope(sample, samples, edge);
    accumulator[offset + sample] +=
        data.getInt16(sample * 2, Endian.little) /
        32768.0 *
        channel.gain *
        envelope;
  }
}

/// Raised-cosine fade at both ends of one station.
double _edgeEnvelope(int sample, int samples, int edge) {
  if (sample < edge) {
    return 0.5 - 0.5 * cos(pi * sample / edge);
  }
  if (sample >= samples - edge) {
    return 0.5 - 0.5 * cos(pi * (samples - sample) / edge);
  }
  return 1;
}

Uint8List _toPcm16(Float64List samples) {
  final bytes = Uint8List(samples.length * 2);
  final data = ByteData.sublistView(bytes);
  for (var sample = 0; sample < samples.length; sample++) {
    final value = (samples[sample] * 32767).round().clamp(-32768, 32767);
    data.setInt16(sample * 2, value, Endian.little);
  }
  return bytes;
}

/// Look-ahead peak limiter.
///
/// Only peaks above [ceiling] are attenuated. The gain reduction is derived
/// from the minimum gain needed over the next few milliseconds, so it starts
/// before the peak instead of clipping it, and it releases slowly to avoid
/// pumping. Unlike a whole-buffer scale this leaves the average level — and
/// therefore the target's RMS — almost untouched.
void _limitPeaks(Float64List samples, double ceiling, int sampleRate) {
  final desiredGain = _desiredGains(samples, ceiling);
  if (desiredGain == null) return;
  final lookAhead = max(1, sampleRate * 5 ~/ 1000);
  final windowGain = _windowMinimum(desiredGain, lookAhead);
  _applyGain(samples, windowGain, exp(-1 / (0.2 * sampleRate)));
}

/// Required gain per sample, or null when nothing has to be limited.
Float64List? _desiredGains(Float64List samples, double ceiling) {
  final count = samples.length;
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
  return needsLimiting ? desiredGain : null;
}

/// Sliding-window minimum over `[index, index + lookAhead]`, so gain reduction
/// is already in place when a peak arrives.
Float64List _windowMinimum(Float64List desiredGain, int lookAhead) {
  final count = desiredGain.length;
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
  return windowGain;
}

void _applyGain(Float64List samples, Float64List windowGain, double release) {
  var gain = 1.0;
  for (var index = 0; index < samples.length; index++) {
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
  const new({
    required this.pcm,
    required this.gain,
    required this.offsetSamples,
  });

  final Uint8List pcm;
  final double gain;
  final int offsetSamples;
}
