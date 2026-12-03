import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_passband.dart';

/// Extra interference layers that can be mixed into the receiver floor.
///
/// The decision record in the audio-realism design keeps these to pile-up-like
/// band noise only; none of them needs a new audio asset because everything is
/// synthesised deterministically from the session seed.
enum NoiseInterference {
  /// Slowly drifting het/whistle tones from an adjacent carrier.
  heterodyneWhistle,

  /// Mains/switch-mode whine: 100/120 Hz harmonics inside the passband.
  mainsHum,

  /// Short bursts of digital/radar hash, high difficulty only.
  digitalHash,

  /// Unintelligible adjacent-channel speech at the passband edges.
  ///
  /// Synthesised from formant-filtered noise and a syllable envelope: it must
  /// sound like "somebody is nearby" without ever exposing a callsign or a
  /// copyable letter. Its level comes from [TrainingDifficulty.adjacentBabbleDb].
  adjacentChannelBabble,
}

/// RMS of the hiss layer before QRN and interference events are added.
///
/// The difficulty bed gain is derived from this value (design §5.1), so it must
/// stay in sync with [generateNoiseBedPcm]. Events are added afterwards and are
/// deliberately not folded into this reference level.
const double noiseBedReferenceRms = 0.12;

/// Receiver noise bed: the sound of an SSB receiver sitting on an empty
/// frequency (design §5.2–5.3).
///
/// Layers, in order:
///
/// 1. Three independently breathing sub-bands covering 300–900, 900–1800 and
///    1800–2700 Hz. This gives both an overall rise/fall and a moving "band
///    swell", which a single sine envelope could never produce.
/// 2. A normalisation of the hiss to [noiseBedReferenceRms] *before* events, so
///    a stronger QRN storm cannot make the hiss quieter.
/// 3. Sparse QRN crashes with an impulse and an exponential tail, scaled
///    relative to the hiss; their average energy is capped so a storm cannot
///    swallow the whole SNR budget.
/// 4. Optional heterodyne whistles, mains hum, digital hash and adjacent-channel
///    babble.
/// 5. An equal-power seam crossfade and a `tanh` safety limiter, so the buffer
///    can loop forever and never hard-clips.
///
/// The output is deterministic for a seed, which keeps a training session
/// reproducible and needs no noise asset in the voice submodule.
Uint8List generateNoiseBedPcm({
  required int seed,
  int sampleRate = 24000,
  Duration duration = const Duration(seconds: 12),
  double qrnPerSecond = 0.35,
  double qrnPeakDb = 18,
  Set<NoiseInterference> interference = const <NoiseInterference>{},
  double? adjacentBabbleDb,
}) {
  final loopSamples = sampleRate * duration.inMilliseconds ~/ 1000;
  if (loopSamples <= 0) return Uint8List(0);

  final fadeSamples = (sampleRate * _seamCrossfade.inMilliseconds ~/ 1000)
      .clamp(1, loopSamples ~/ 4);
  final totalSamples = loopSamples + fadeSamples;
  final random = Random(seed);

  // 1. Sub-band hiss with independent slow envelopes.
  final buffer = _generateHiss(
    random: random,
    sampleRate: sampleRate,
    totalSamples: totalSamples,
    loopSamples: loopSamples,
  );

  // 2. Normalise the hiss only. Events are added after this point.
  _normalizeRms(buffer, loopSamples, noiseBedReferenceRms);
  final hissRms = noiseBedReferenceRms;

  // 3. Narrow-band interference, then impulse layers.
  if (interference.contains(NoiseInterference.heterodyneWhistle)) {
    _addWhistles(
      buffer,
      random,
      sampleRate: sampleRate,
      loopSamples: loopSamples,
      hissRms: hissRms,
    );
  }
  if (interference.contains(NoiseInterference.mainsHum)) {
    _addMainsHum(
      buffer,
      random,
      sampleRate: sampleRate,
      loopSamples: loopSamples,
      hissRms: hissRms,
    );
  }
  if (interference.contains(NoiseInterference.adjacentChannelBabble) &&
      adjacentBabbleDb != null) {
    _addAdjacentBabble(
      buffer,
      random,
      sampleRate: sampleRate,
      loopSamples: loopSamples,
      hissRms: hissRms,
      levelDb: adjacentBabbleDb,
    );
  }
  _addNoiseBursts(
    buffer,
    random,
    sampleRate: sampleRate,
    loopSamples: loopSamples,
    ratePerSecond: qrnPerSecond,
    peakDb: qrnPeakDb,
    hissRms: hissRms,
    minDurationMs: 30,
    maxDurationMs: 200,
    decaying: true,
  );
  if (interference.contains(NoiseInterference.digitalHash)) {
    _addNoiseBursts(
      buffer,
      random,
      sampleRate: sampleRate,
      loopSamples: loopSamples,
      ratePerSecond: 0.25,
      peakDb: 8,
      hissRms: hissRms,
      minDurationMs: 100,
      maxDurationMs: 500,
      decaying: false,
    );
  }

  // 4. Seam crossfade and soft limiter.
  final loop = _seamCrossfadeBuffer(buffer, loopSamples, fadeSamples);
  final bytes = Uint8List(loopSamples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < loopSamples; index++) {
    // A ceiling-aware tanh leaves the hiss almost untouched (0.12 → 0.119) but
    // rounds the rare QRN peaks below -1 dBFS instead of hard-clipping them.
    final value = _outputPeakCeiling * _tanh(loop[index] / _outputPeakCeiling);
    data.setInt16(index * 2, (value * 32767).round(), Endian.little);
  }
  return bytes;
}

Float64List _generateHiss({
  required Random random,
  required int sampleRate,
  required int totalSamples,
  required int loopSamples,
}) {
  final output = Float64List(totalSamples);
  // Splitting the passband into three independently moving bands gives the
  // "band swell" of real propagation noise without any runtime timer.
  const bands = <(double, double)>[(300, 900), (900, 1800), (1800, 2700)];

  for (final band in bands) {
    final highPass = Biquad.highPass(sampleRate, band.$1, 0.70710678);
    final lowPass = Biquad.lowPass(sampleRate, band.$2, 0.70710678);
    final envelope = _SlowEnvelope(
      random: random,
      loopSamples: loopSamples,
      sampleRate: sampleRate,
      // Per-band depth; the three independent bands combine to roughly the
      // 4–6 dB peak-to-trough the design asks for at the bed level.
      depthDb: 6.0,
    );
    for (var index = 0; index < totalSamples; index++) {
      final white = random.nextDouble() * 2 - 1;
      final shaped = lowPass.process(highPass.process(white));
      output[index] += shaped * envelope.valueAt(index);
    }
  }
  return output;
}

void _normalizeRms(Float64List buffer, int measureSamples, double targetRms) {
  var sumSquares = 0.0;
  for (var index = 0; index < measureSamples; index++) {
    sumSquares += buffer[index] * buffer[index];
  }
  final rms = sqrt(sumSquares / measureSamples);
  if (rms <= 0) return;
  final scale = targetRms / rms;
  for (var index = 0; index < buffer.length; index++) {
    buffer[index] *= scale;
  }
}

void _addWhistles(
  Float64List buffer,
  Random random, {
  required int sampleRate,
  required int loopSamples,
  required double hissRms,
}) {
  final count = 1 + random.nextInt(3);
  for (var tone = 0; tone < count; tone++) {
    final minDuration = (0.5 * sampleRate).round();
    final maxStart = max(0, loopSamples - minDuration);
    final start = maxStart == 0 ? 0 : random.nextInt(maxStart);
    final duration = min(
      ((1 + random.nextDouble() * 4) * sampleRate).round(),
      loopSamples - start,
    );
    if (duration <= 2) continue;

    final frequency = 300 + random.nextDouble() * 2200;
    final omega = 2 * pi * frequency / sampleRate;
    final phase = random.nextDouble() * 2 * pi;
    // A slow wobble, not a fixed carrier: the adjacent station is drifting.
    final driftHz = 5 + random.nextDouble() * 15;
    final driftRate = 0.1 + random.nextDouble() * 0.2;
    final driftPhase = random.nextDouble() * 2 * pi;
    final modulationIndex = driftHz / driftRate;
    final amplitude =
        hissRms * pow(10, (3 + random.nextDouble() * 7) / 20).toDouble();
    final edge = min((0.25 * sampleRate).round(), duration ~/ 2);

    for (var offset = 0; offset < duration; offset++) {
      final window = _window(offset, duration, edge);
      if (window <= 0) continue;
      final drift =
          modulationIndex *
          sin(2 * pi * driftRate * offset / sampleRate + driftPhase);
      buffer[start + offset] +=
          amplitude * window * sin(omega * offset + phase + drift);
    }
  }
}

void _addMainsHum(
  Float64List buffer,
  Random random, {
  required int sampleRate,
  required int loopSamples,
  required double hissRms,
}) {
  final loopSeconds = loopSamples / sampleRate;
  final requested = random.nextBool() ? 100.0 : 120.0;
  // Integer cycles over the loop keep the hum seam-free.
  final cycles = max(1, (requested * loopSeconds).round());
  final fundamental = cycles / loopSeconds;

  final hum = Float64List(loopSamples);
  for (var harmonic = 1; harmonic * fundamental <= 2700; harmonic++) {
    final frequency = harmonic * fundamental;
    if (frequency < 300) continue;
    final omega = 2 * pi * frequency / sampleRate;
    final amplitude = 1 / harmonic;
    for (var index = 0; index < loopSamples; index++) {
      hum[index] += amplitude * sin(omega * index);
    }
  }

  // Keep the continuous hum well below the hiss: it should be audible as a
  // whine, not raise the overall floor by several dB.
  final targetRms = hissRms * pow(10, -8 / 20).toDouble();
  final scale = _scaleToRms(hum, targetRms);
  for (var index = 0; index < loopSamples; index++) {
    buffer[index] += hum[index] * scale;
  }
}

/// Adds unintelligible adjacent-channel speech at the passband edges.
///
/// Every stream is formant-filtered noise gated by a 3–6 Hz syllable envelope
/// and a much slower on/off burst, so it reads as "another QSO nearby" without
/// ever carrying a letter, a word or a callsign. The layer is scaled relative
/// to the hiss, which keeps the total floor budget predictable.
void _addAdjacentBabble(
  Float64List buffer,
  Random random, {
  required int sampleRate,
  required int loopSamples,
  required double hissRms,
  required double levelDb,
}) {
  final babble = Float64List(loopSamples);
  // 2–4 streams, alternating between the low and high passband edges.
  final streamCount = 2 + random.nextInt(3);

  for (var stream = 0; stream < streamCount; stream++) {
    final lowSide = stream.isEven;
    final base = lowSide
        ? 250 + random.nextDouble() * 250
        : 2200 + random.nextDouble() * 450;
    final formantRatios = lowSide
        ? const <double>[1.0, 1.35, 1.7]
        : const <double>[1.0, 1.06, 1.14];
    final filters = <Biquad>[
      for (final ratio in formantRatios)
        Biquad.bandPass(sampleRate, base * ratio, 6),
    ];

    final syllableHz = 3 + random.nextDouble() * 3;
    final syllablePhase = random.nextDouble() * 2 * pi;
    // A slow burst gate turns the stream into an intermittent conversation
    // instead of a permanent buzz.
    final pauseHz = 0.12 + random.nextDouble() * 0.2;
    final pausePhase = random.nextDouble() * 2 * pi;
    final tremoloHz = 0.2 + random.nextDouble() * 0.4;
    final tremoloPhase = random.nextDouble() * 2 * pi;
    final weight = 0.6 + random.nextDouble() * 0.4;

    for (var index = 0; index < loopSamples; index++) {
      final white = random.nextDouble() * 2 - 1;
      var sample = 0.0;
      for (final filter in filters) {
        sample += filter.process(white);
      }
      final seconds = index / sampleRate;
      final syllable = sin(2 * pi * syllableHz * seconds + syllablePhase);
      final gate = syllable > 0 ? syllable * syllable : 0.0;
      final pause =
          0.35 +
          0.65 * (0.5 + 0.5 * sin(2 * pi * pauseHz * seconds + pausePhase));
      final tremolo =
          0.85 + 0.15 * sin(2 * pi * tremoloHz * seconds + tremoloPhase);
      babble[index] += sample * gate * pause * tremolo * weight;
    }
  }

  var sumSquares = 0.0;
  for (var index = 0; index < loopSamples; index++) {
    sumSquares += babble[index] * babble[index];
  }
  final rms = sqrt(sumSquares / loopSamples);
  if (rms <= 0) return;

  final targetRms = hissRms * pow(10, levelDb / 20).toDouble();
  final scale = targetRms / rms;
  for (var index = 0; index < loopSamples; index++) {
    buffer[index] += babble[index] * scale;
  }
}

void _addNoiseBursts(
  Float64List buffer,
  Random random, {
  required int sampleRate,
  required int loopSamples,
  required double ratePerSecond,
  required double peakDb,
  required double hissRms,
  required double minDurationMs,
  required double maxDurationMs,
  required bool decaying,
}) {
  if (ratePerSecond <= 0) return;

  final bursts = Float64List(loopSamples);
  // A slow activity envelope turns a uniform sprinkle of crashes into "a
  // storm, then a quiet stretch" (design §5.3).
  final activity = decaying
      ? _SlowEnvelope(
          random: random,
          loopSamples: loopSamples,
          sampleRate: sampleRate,
          depthDb: 6,
        )
      : null;

  var remaining = 0;
  var burstLength = 0;
  var envelope = 0.0;
  var decay = 1.0;

  for (var index = 0; index < loopSamples; index++) {
    if (remaining <= 0) {
      final rate = ratePerSecond * (activity?.valueAt(index) ?? 1.0);
      final probability = max(0.0, rate) / sampleRate;
      if (random.nextDouble() < probability) {
        final milliseconds =
            minDurationMs +
            random.nextDouble() * (maxDurationMs - minDurationMs);
        burstLength = max(1, (milliseconds * sampleRate / 1000).round());
        remaining = min(burstLength, loopSamples - index);
        envelope = 0.6 + random.nextDouble() * 0.4;
        decay = decaying ? exp(-4 / burstLength) : 1.0;
      }
    }
    if (remaining <= 0) continue;

    double shape;
    if (decaying) {
      shape = envelope;
      envelope *= decay;
    } else {
      final offset = burstLength - remaining;
      final edge = min((0.02 * sampleRate).round(), max(1, burstLength ~/ 2));
      shape = envelope * _window(offset, burstLength, edge);
    }
    bursts[index] += (random.nextDouble() * 2 - 1) * shape;
    remaining--;
  }

  // Filter the whole event layer so its crashes have the same passband colour
  // as the hiss instead of sounding like clean digital clicks.
  final filter = SsbPassbandFilter(sampleRate: sampleRate);
  var peak = 0.0;
  var sumSquares = 0.0;
  for (var index = 0; index < loopSamples; index++) {
    final value = filter.process(bursts[index]);
    bursts[index] = value;
    final magnitude = value.abs();
    if (magnitude > peak) peak = magnitude;
    sumSquares += value * value;
  }
  if (peak <= 0) return;

  final targetPeak = hissRms * pow(10, peakDb / 20).toDouble();
  var scale = targetPeak / peak;

  // Energy guard: a very loud, very frequent crash layer must not make the
  // total noise several times the calibrated hiss. Without this the target SNR
  // would no longer match the difficulty. The cap still leaves crashes well
  // above the floor in peak terms; it only limits their average energy.
  final burstRms = sqrt(sumSquares / loopSamples);
  final capRms = hissRms * min(0.6, 0.35 + peakDb / 80);
  final scaledRms = burstRms * scale;
  if (scaledRms > capRms) {
    scale *= capRms / scaledRms;
  }

  for (var index = 0; index < loopSamples; index++) {
    buffer[index] += bursts[index] * scale;
  }
}

double _scaleToRms(Float64List buffer, double targetRms) {
  var sumSquares = 0.0;
  for (final value in buffer) {
    sumSquares += value * value;
  }
  final rms = sqrt(sumSquares / buffer.length);
  if (rms <= 0) return 0;
  return targetRms / rms;
}

Float64List _seamCrossfadeBuffer(
  Float64List source,
  int loopSamples,
  int fadeSamples,
) {
  final loop = Float64List(loopSamples);
  for (var index = 0; index < loopSamples; index++) {
    if (index < fadeSamples) {
      final theta = (pi / 2) * index / fadeSamples;
      loop[index] =
          source[index] * sin(theta) + source[loopSamples + index] * cos(theta);
    } else {
      loop[index] = source[index];
    }
  }
  return loop;
}

double _window(int offset, int length, int edge) {
  if (offset < edge) {
    return 0.5 - 0.5 * cos(pi * offset / edge);
  }
  if (offset > length - edge) {
    return 0.5 - 0.5 * cos(pi * (length - offset) / edge);
  }
  return 1;
}

double _tanh(double value) {
  if (value > 20) return 1;
  if (value < -20) return -1;
  final exponential = exp(2 * value);
  return (exponential - 1) / (exponential + 1);
}

/// Loop length of the seam crossfade; long enough to hide the wrap without
/// noticeably shortening the useful noise.
const Duration _seamCrossfade = Duration(milliseconds: 100);

/// Soft-limit ceiling for the generated bed: -1 dBFS.
const double _outputPeakCeiling = 0.891;

/// Multi-scale, loop-periodic envelope.
///
/// Components are integer cycles over the loop, so the envelope (and therefore
/// the seam) is continuous. Values are evaluated every [_blockSamples] and
/// interpolated, which keeps the per-sample cost to a multiply-add instead of a
/// `pow` call.
class _SlowEnvelope {
  _SlowEnvelope({
    required Random random,
    required int loopSamples,
    required int sampleRate,
    required double depthDb,
  }) : _loopSeconds = loopSamples / sampleRate,
       _sampleRate = sampleRate {
    const weights = <double>[0.40, 0.25, 0.15, 0.12, 0.08];
    const cycles = <int>[1, 2, 3, 6, 12];
    _components = List<_EnvelopeComponent>.generate(cycles.length, (index) {
      return _EnvelopeComponent(
        // A little jitter avoids every session sharing the same rhythm.
        cycles: cycles[index] + random.nextInt(2),
        phase: random.nextDouble() * 2 * pi,
        amplitudeDb: depthDb * weights[index],
      );
    });
  }

  static const int _blockSamples = 64;

  final double _loopSeconds;
  final int _sampleRate;
  late final List<_EnvelopeComponent> _components;

  int _cachedBlock = -1;
  double _cachedStart = 1;
  double _cachedEnd = 1;
  double _cachedStartLinear = 1;
  double _cachedEndLinear = 1;

  double valueAt(int index) {
    final block = index ~/ _blockSamples;
    if (block != _cachedBlock) {
      _cachedBlock = block;
      _cachedStart = _evaluateDb(block * _blockSamples);
      _cachedEnd = _evaluateDb((block + 1) * _blockSamples);
      _cachedStartLinear = pow(10, _cachedStart / 20).toDouble();
      _cachedEndLinear = pow(10, _cachedEnd / 20).toDouble();
    }
    final fraction = (index - block * _blockSamples) / _blockSamples;
    return _cachedStartLinear +
        (_cachedEndLinear - _cachedStartLinear) * fraction;
  }

  double _evaluateDb(int index) {
    final seconds = index / _sampleRate;
    var gainDb = 0.0;
    for (final component in _components) {
      gainDb +=
          component.amplitudeDb *
          sin(
            2 * pi * component.cycles * seconds / _loopSeconds +
                component.phase,
          );
    }
    return gainDb;
  }
}

class _EnvelopeComponent {
  const _EnvelopeComponent({
    required this.cycles,
    required this.phase,
    required this.amplitudeDb,
  });

  final int cycles;
  final double phase;
  final double amplitudeDb;
}
