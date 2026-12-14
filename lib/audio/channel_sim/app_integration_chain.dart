part of 'app_integration.dart';

/// Station-relative QSB envelope parameters of one incoming clip.
class _QsbPlan {
  const new({
    required this.enabled,
    required this.startPhase,
    required this.angularRate,
    required this.sampleRate,
  });

  final bool enabled;
  final double startPhase;
  final double angularRate;
  final double sampleRate;
}

/// The per-clip receive chain: prepare → filter → mix.
extension _IncomingChain on SsbChannelSession {
  /// Steps 1-2: level normalisation, playback speed and carrier offset.
  Uint8List _prepareClip(Uint8List pcm, SsbIncomingOptions options) {
    // 1. Level-normalise raw voice and apply difficulty playback speed.
    var current = options.normalize ? normalizeSpeechPcm(pcm) : pcm;
    current = resamplePcmLinear(current, profile.playbackRate);

    // 2. Subtle per-station carrier tuning offset (Run / S&P, Standard+).
    if (options.applySignalPlan &&
        profile.difficulty != TrainingDifficulty.beginner) {
      final maxOffsetHz = profile.difficulty == TrainingDifficulty.advanced
          ? 35.0
          : 20.0;
      final offsetHz = (_stationRandom.nextDouble() * 2.0 - 1.0) * maxOffsetHz;
      if (offsetHz.abs() >= 3.0) {
        current = frequencyShiftPcm(
          current,
          shiftHz: offsetHz,
          sampleRate: simConfig.sampleRate,
          bandLimit: false,
        );
      }
    }
    return current;
  }

  /// Steps 3-4: TX speech processor, the shared IF filter and re-normalisation.
  Float64List _filteredSamples(Uint8List pcm, SsbIncomingOptions options) {
    final count = pcm.length ~/ 2;
    if (count == 0) return Float64List(0);

    final inData = ByteData.sublistView(pcm);
    final samples = Float64List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = inData.getInt16(i * 2, Endian.little) / 32768.0;
    }

    if (options.applySignalPlan) {
      _applyProcessor(samples, count);
    }

    _ifFilter
      ..reset()
      ..processInPlace(samples, count);

    if (options.normalize) {
      _renormalise(samples, count);
    }
    return samples;
  }

  /// Gentle RF speech processor: lifts quiet syllables slightly and trims vocal
  /// transients like an amateur transceiver mic compressor.
  void _applyProcessor(Float64List samples, int count) {
    final procDrive = switch (profile.difficulty) {
      TrainingDifficulty.beginner => 1.15,
      TrainingDifficulty.standard => 1.55,
      TrainingDifficulty.advanced => 1.85,
    };
    final invNorm = 1.0 / _tanh(procDrive * 0.35);
    for (var i = 0; i < count; i++) {
      samples[i] = 0.35 * _tanh(samples[i] * procDrive) * invNorm;
    }
  }

  /// Re-normalises post-IF active RMS so cutting <300 Hz and >2700 Hz never
  /// silently shifts the station's SNR relative to the noise bed.
  void _renormalise(Float64List samples, int count) {
    final activeRms = _activeRms(samples, count);
    if (activeRms <= 1e-6) return;
    final scale = referenceSpeechRms / activeRms;
    for (var i = 0; i < count; i++) {
      samples[i] *= scale;
    }
  }

  /// Step 5: strength spread, QSB, in-signal noise, volume and soft edges.
  Uint8List _renderClip(Float64List samples, SsbIncomingOptions options) {
    final count = samples.length;
    final sampleRate = simConfig.sampleRate;
    final stationGain = options.applySignalPlan ? _nextStationGain() : 1.0;
    final startPhase = _qsbPhase;
    final angularRate = 2.0 * math.pi * profile.qsbRate;
    final qsb = _QsbPlan(
      enabled:
          options.applySignalPlan &&
          profile.qsbDepth > 0 &&
          profile.qsbRate > 0,
      startPhase: startPhase,
      angularRate: angularRate,
      sampleRate: sampleRate.toDouble(),
    );
    final fadeSamples = math.min(
      math.max(1, sampleRate * 8 ~/ 1000),
      count ~/ 4,
    );
    final volume = profile.volume;

    final output = Uint8List(count * 2);
    final outData = ByteData.sublistView(output);
    for (var i = 0; i < count; i++) {
      final combined =
          (samples[i] *
                  stationGain *
                  _qsbFactor(i, qsb) *
                  _edgeAt(i, count, fadeSamples) +
              _clipNoise()) *
          volume;
      final limited = _softLimit(
        combined,
        SsbChannelSession._outputPeakCeiling,
      );
      outData.setInt16(
        i * 2,
        (limited * 32767.0).round().clamp(-32768, 32767),
        Endian.little,
      );
    }

    if (options.applySignalPlan && profile.qsbRate > 0) {
      _qsbPhase =
          (startPhase + (count / sampleRate) * angularRate) % (2.0 * math.pi);
    }
    return output;
  }

  double _qsbFactor(int index, _QsbPlan plan) {
    if (!plan.enabled) return 1;
    final sec = index / plan.sampleRate;
    return 1.0 -
        profile.qsbDepth *
            (0.5 + 0.5 * math.sin(plan.startPhase + sec * plan.angularRate));
  }

  /// Raised-cosine fade at both edges of the clip.
  double _edgeAt(int index, int count, int fadeSamples) {
    if (index < fadeSamples) {
      return 0.5 - 0.5 * math.cos(math.pi * index / fadeSamples);
    }
    if (index >= count - fadeSamples) {
      return 0.5 - 0.5 * math.cos(math.pi * (count - 1 - index) / fadeSamples);
    }
    return 1;
  }

  /// Calibrated in-signal elliptic noise for one sample.
  double _clipNoise() {
    if (_inSignalNoiseScale == 0) return 0;
    return _noiseShaper!.process(_noiseRandom.nextAudioUnit() * 2.0 - 1.0) *
        _inSignalNoiseScale;
  }
}

double _activeRms(Float64List samples, int count) {
  var peak = 0.0;
  for (var i = 0; i < count; i++) {
    final mag = samples[i].abs();
    if (mag > peak) peak = mag;
  }
  if (peak <= 1e-9) return 0;

  final threshold = math.max(peak * 0.02, 0.003);
  var start = 0;
  while (start < count && samples[start].abs() < threshold) {
    start++;
  }
  var end = count;
  while (end > start && samples[end - 1].abs() < threshold) {
    end--;
  }
  if (end <= start) return 0;

  var sumSq = 0.0;
  for (var i = start; i < end; i++) {
    final v = samples[i];
    sumSq += v * v;
  }
  return math.sqrt(sumSq / (end - start));
}

double _softLimit(double x, double ceiling) {
  final knee = ceiling * 0.80;
  final ax = x.abs();
  if (ax <= knee) return x;
  final headroom = ceiling - knee;
  final shaped = knee + headroom * _tanh((ax - knee) / headroom);
  return x < 0 ? -shaped : shaped;
}

double _tanh(double x) {
  if (x > 10.0) return 1;
  if (x < -10.0) return -1;
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}
