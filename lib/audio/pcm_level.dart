import 'dart:math';
import 'dart:typed_data';

/// Full-scale RMS of a normalised incoming voice clip (design §5.1): -20 dBFS.
const double referenceSpeechRms = 0.1;

/// Peak ceiling applied after normalisation: -3 dBFS.
const double speechPeakCeiling = 0.7079457843841379;

/// Measured level of a 16-bit mono PCM clip.
class PcmLevel {
  const new({
    required this.rms,
    required this.peak,
    required this.startSample,
    required this.endSample,
  });

  /// RMS of the active region, in full-scale units.
  final double rms;

  /// Absolute peak of the whole clip, in full-scale units.
  final double peak;

  /// First and last sample of the active region (inclusive start, exclusive
  /// end).
  final int startSample;
  final int endSample;

  bool get isSilent => endSample <= startSample || rms <= 0;
}

/// Measures the active-region RMS and the peak of 16-bit little-endian mono
/// PCM.
///
/// Leading/trailing silence is excluded from the RMS so a clip with padded
/// silence is normalised by the part a listener actually hears. A sample is
/// considered active when it exceeds a small threshold relative to the clip's
/// peak.
PcmLevel measurePcmLevel(Uint8List pcm) {
  final count = pcm.length ~/ 2;
  if (count == 0) {
    return const PcmLevel(rms: 0, peak: 0, startSample: 0, endSample: 0);
  }

  final data = ByteData.sublistView(pcm);
  final peak = _clipPeak(data, count);
  if (peak == 0) {
    return const PcmLevel(rms: 0, peak: 0, startSample: 0, endSample: 0);
  }

  final threshold = max(peak * 0.02, 0.003);
  final start = _firstActive(data, count, threshold);
  final end = _lastActive(data, count, start, threshold);
  if (end <= start) {
    return PcmLevel(rms: 0, peak: peak, startSample: 0, endSample: 0);
  }

  return PcmLevel(
    rms: _regionRms(data, start, end),
    peak: peak,
    startSample: start,
    endSample: end,
  );
}

/// Absolute peak of the whole clip, in full-scale units.
double _clipPeak(ByteData data, int count) {
  var peak = 0.0;
  for (var index = 0; index < count; index++) {
    final value = data.getInt16(index * 2, Endian.little).abs() / 32768.0;
    if (value > peak) peak = value;
  }
  return peak;
}

int _firstActive(ByteData data, int count, double threshold) {
  var start = 0;
  while (start < count &&
      data.getInt16(start * 2, Endian.little).abs() / 32768.0 < threshold) {
    start++;
  }
  return start;
}

int _lastActive(ByteData data, int count, int start, double threshold) {
  var end = count;
  while (end > start &&
      data.getInt16((end - 1) * 2, Endian.little).abs() / 32768.0 < threshold) {
    end--;
  }
  return end;
}

double _regionRms(ByteData data, int start, int end) {
  var sumSquares = 0.0;
  for (var index = start; index < end; index++) {
    final value = data.getInt16(index * 2, Endian.little) / 32768.0;
    sumSquares += value * value;
  }
  return sqrt(sumSquares / (end - start));
}

/// Scales [pcm] so its active-region RMS equals [targetRms], while keeping the
/// absolute peak at or below [peakCeiling].
///
/// The peak ceiling wins when a clip is too "spiky" to reach the target level
/// without clipping; that is the same trade-off a real AGC makes.
Uint8List normalizeSpeechPcm(
  Uint8List pcm, {
  double targetRms = referenceSpeechRms,
  double peakCeiling = speechPeakCeiling,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0) return Uint8List(0);

  final level = measurePcmLevel(pcm);
  if (level.isSilent) return Uint8List.fromList(pcm);

  var scale = targetRms / level.rms;
  if (level.peak > 0) {
    final peakScale = peakCeiling / level.peak;
    if (peakScale < scale) scale = peakScale;
  }

  final input = ByteData.sublistView(pcm);
  final output = Uint8List(count * 2);
  final data = ByteData.sublistView(output);
  for (var index = 0; index < count; index++) {
    final value = input.getInt16(index * 2, Endian.little) * scale;
    data.setInt16(index * 2, value.round().clamp(-32768, 32767), Endian.little);
  }
  return output;
}

/// Linear-interpolating resample of 16-bit mono PCM.
///
/// A rate above 1 plays the clip faster and shortens it; a rate below 1 slows
/// it down. Used both for the session playback rate and for the per-station
/// speech-rate jitter inside a pile-up, so the two never implement their own
/// slightly different resampler.
Uint8List resamplePcmLinear(Uint8List pcm, double rate) {
  if (rate <= 1.001 || rate <= 0) return Uint8List.fromList(pcm);
  final inputSamples = pcm.length ~/ 2;
  if (inputSamples == 0) return Uint8List(0);
  final outputSamples = max(1, (inputSamples / rate).floor());
  final input = ByteData.sublistView(pcm);
  final output = Uint8List(outputSamples * 2);
  final outputData = ByteData.sublistView(output);
  for (var index = 0; index < outputSamples; index++) {
    final position = index * rate;
    final left = min(position.floor(), inputSamples - 1);
    final right = min(inputSamples - 1, left + 1);
    final fraction = position - left;
    final a = input.getInt16(left * 2, Endian.little);
    final b = input.getInt16(right * 2, Endian.little);
    outputData.setInt16(
      index * 2,
      (a + (b - a) * fraction).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return output;
}

/// RMS of a 16-bit mono PCM clip over its full length, in full-scale units.
double pcmRms(Uint8List pcm) {
  final count = pcm.length ~/ 2;
  if (count == 0) return 0;
  final data = ByteData.sublistView(pcm);
  var sumSquares = 0.0;
  for (var index = 0; index < count; index++) {
    final value = data.getInt16(index * 2, Endian.little) / 32768.0;
    sumSquares += value * value;
  }
  return sqrt(sumSquares / count);
}

/// Time-budgeted, cooperatively yielding variant of [pcmRms].
///
/// Used by the main-thread noise-bed fallback so the 1.44 MB scan never blocks
/// the audio callback for longer than [budget].
Future<double> pcmRmsAsync(
  Uint8List pcm, {
  Duration budget = const Duration(milliseconds: 4),
  bool Function()? isAudioActive,
}) async {
  final count = pcm.length ~/ 2;
  if (count == 0) return 0;
  final data = ByteData.sublistView(pcm);
  var sumSquares = 0.0;
  const chunk = 16384;
  final watch = Stopwatch()..start();
  for (var start = 0; start < count; start += chunk) {
    final end = min(count, start + chunk);
    for (var index = start; index < end; index++) {
      final value = data.getInt16(index * 2, Endian.little) / 32768.0;
      sumSquares += value * value;
    }
    if (watch.elapsed >= budget) {
      watch.stop();
      await Future<void>.delayed(
        (isAudioActive?.call() ?? false)
            ? const Duration(milliseconds: 12)
            : Duration.zero,
      );
      watch
        ..reset()
        ..start();
    }
  }
  return sqrt(sumSquares / count);
}
