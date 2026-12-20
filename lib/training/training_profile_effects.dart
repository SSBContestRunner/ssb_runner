part of 'training_profile.dart';

/// Applies deterministic, deliberately modest effects to remote-station PCM.
///
/// Input/output is mono 16-bit little-endian PCM at the project's 24 kHz rate.
/// One instance is created per session so the QSB phase is continuous across
/// clips instead of restarting from the loudest point every transmission.
/// The in-signal SNR noise, the receiver noise bed, and incoming contest
/// speech all share the same 8th-order elliptic 300–2700 Hz SSB IF filter, so
/// every receive layer has one cohesive transceiver timbre.
class AudioTrainingEffects {
  new(this.profile)
    : _random = SessionRandom(profile.audioSeed),
      _noiseShaper = profile.resolved.noise.clip.enabled
          ? SsbNoiseShaper()
          : null {
    // The switch is the explicit enabled flag, never `relativeDb <= 0`: a
    // 0 dB in-signal noise target equals the speech RMS and must stay audible.
    final clip = profile.resolved.noise.clip;
    _noiseScale = _noiseShaper == null
        ? 0
        : referenceSpeechRms *
              pow(10, -clip.relativeDb / 20) /
              _noiseShaper.inBandWhiteRms;
  }

  final AudioTrainingProfile profile;
  final SessionRandom _random;

  /// Session-level SSB passband for the in-signal noise. Null when no noise
  /// is requested; keeping the instance alive makes the noise continuous
  /// across clips instead of restarting with a filter transient each time.
  final SsbNoiseShaper? _noiseShaper;

  /// Scale that turns the shaper's unit-white output into the requested
  /// absolute RMS relative to the normalised speech level.
  late final double _noiseScale;

  /// Session-level QSB phase in radians, carried across clips.
  double _phase = 0;

  double get phase => _phase;

  /// Applies the receive chain to one inbound clip.
  ///
  /// Set [normalize] to false when the caller has already normalised the clip
  /// (pile-up normalises each station before mixing, then mixes linearly).
  /// Set [applyQsb] to false when the caller already applied a per-station QSB
  /// envelope before mixing, so the whole mix is not faded a second time.
  /// Set [applyVolume] to false when the caller applies user volume after a
  /// downstream level envelope (such as `SsbChannelSession`).
  Uint8List apply(
    Uint8List pcm, {
    bool normalize = true,
    bool applyQsb = true,
    bool applyVolume = true,
  }) {
    if (pcm.isEmpty) return pcm;
    final levelled = normalize ? normalizeSpeechPcm(pcm) : pcm;
    final bytes = Uint8List.fromList(
      resamplePcmLinear(levelled, profile.playbackRate),
    );
    final data = ByteData.sublistView(bytes);
    final qsb = profile.resolved.environment.qsb;
    final fade = (
      enabled: applyQsb && qsb != null,
      depth: qsb?.depth ?? 0,
      startPhase: _phase,
      angularRate: 2 * pi * (qsb?.rate ?? 0),
    );
    final volume = applyVolume ? profile.volume : 1.0;
    _processSamples(data, bytes.length, volume, fade);
    if (fade.enabled && fade.angularRate > 0) {
      final seconds = (bytes.length / 2) / _sampleRate;
      _phase = (fade.startPhase + seconds * fade.angularRate) % (2 * pi);
    }
    return bytes;
  }

  static const double _sampleRate = 24000;

  void _processSamples(
    ByteData data,
    int length,
    double volume,
    _FadeParams fade,
  ) {
    for (var offset = 0; offset + 1 < length; offset += 2) {
      final sample = data.getInt16(offset, Endian.little) / 32768.0;
      final second = (offset / 2) / _sampleRate;
      final value = (sample * _fadeAt(fade, second) + _noiseSample()) * volume;
      data.setInt16(
        offset,
        (value * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
  }

  double _fadeAt(_FadeParams fade, double second) => fade.enabled
      ? 1 -
            fade.depth *
                (0.5 + 0.5 * sin(fade.startPhase + second * fade.angularRate))
      : 1.0;

  double _noiseSample() {
    final shaper = _noiseShaper;
    if (shaper == null) return 0;
    return shaper.process(_random.nextAudioUnit() * 2 - 1) * _noiseScale;
  }
}

typedef _FadeParams = ({
  bool enabled,
  double depth,
  double startPhase,
  double angularRate,
});

/// The QSB fade envelope applied to one station's PCM.
///
/// Pile-up needs one envelope per station. Applying the envelope to the mixed
/// buffer would make every caller fade together, which the ear hears as a
/// single source instead of several operators.
class QsbEnvelope {
  const new({
    required this.depth,
    required this.rate,
    this.phase = 0,
    this.sampleRate = 24000,
  });

  final double depth;
  final double rate;
  final double phase;
  final double sampleRate;
}

/// Applies only the QSB envelope to 16-bit mono PCM.
Uint8List applyQsbEnvelope(Uint8List pcm, QsbEnvelope envelope) {
  final count = pcm.length ~/ 2;
  if (count == 0 || envelope.depth <= 0 || envelope.rate <= 0) {
    return Uint8List.fromList(pcm);
  }

  final input = ByteData.sublistView(pcm);
  final output = Uint8List(count * 2);
  final data = ByteData.sublistView(output);
  final angularRate = 2 * pi * envelope.rate / envelope.sampleRate;
  for (var index = 0; index < count; index++) {
    final envelopeValue =
        1 -
        envelope.depth *
            (0.5 + 0.5 * sin(envelope.phase + index * angularRate));
    final value = (input.getInt16(index * 2, Endian.little) * envelopeValue)
        .round()
        .clamp(-32768, 32767);
    data.setInt16(index * 2, value, Endian.little);
  }
  return output;
}
