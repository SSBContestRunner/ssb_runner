import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_if_filter.dart';

/// Direct-form-I RBJ biquad.
///
/// Shared by the receiver noise bed and the in-signal SNR noise so both are
/// shaped by exactly the same SSB passband.
class Biquad {
  new _(({double b0, double b1, double b2}) b, ({double a1, double a2}) a)
    : _b0 = b.b0,
      _b1 = b.b1,
      _b2 = b.b2,
      _a1 = a.a1,
      _a2 = a.a2;

  factory lowPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    return Biquad._(
      (
        b0: (1 - cosOmega) / 2 / a0,
        b1: (1 - cosOmega) / a0,
        b2: (1 - cosOmega) / 2 / a0,
      ),
      (a1: -2 * cosOmega / a0, a2: (1 - alpha) / a0),
    );
  }

  factory highPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    return Biquad._(
      (
        b0: (1 + cosOmega) / 2 / a0,
        b1: -(1 + cosOmega) / a0,
        b2: (1 + cosOmega) / 2 / a0,
      ),
      (a1: -2 * cosOmega / a0, a2: (1 - alpha) / a0),
    );
  }

  /// Constant-peak-gain band-pass, used for the adjacent-channel babble
  /// formants so each stream stays inside its own sliver of the passband.
  factory bandPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    return Biquad._(
      (b0: alpha / a0, b1: 0, b2: -alpha / a0),
      (a1: -2 * cosOmega / a0, a2: (1 - alpha) / a0),
    );
  }

  /// RBJ peaking EQ.
  ///
  /// Used to give two stations with the same accent a different timbre: a
  /// couple of dB around 1.2 kHz is enough for the ear to hear a second
  /// operator without touching the intelligibility of the letters.
  factory peaking(int sampleRate, double frequency, double q, double gainDb) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final sinOmega = sin(omega);
    final alpha = sinOmega / (2 * q);
    final a = pow(10, gainDb / 40).toDouble();
    final a0 = 1 + alpha / a;
    return Biquad._(
      (
        b0: (1 + alpha * a) / a0,
        b1: -2 * cosOmega / a0,
        b2: (1 - alpha * a) / a0,
      ),
      (a1: -2 * cosOmega / a0, a2: (1 - alpha / a) / a0),
    );
  }

  double _b0;
  double _b1;
  double _b2;
  double _a1;
  double _a2;

  double _x1 = 0;
  double _x2 = 0;
  double _y1 = 0;
  double _y2 = 0;

  /// Retunes a low-pass in place, keeping the filter state.
  ///
  /// Used by the noise bed for slowly drifting bands: resetting the state every
  /// block would turn the drift into a train of clicks.
  void setLowPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    _b0 = (1 - cosOmega) / 2 / a0;
    _b1 = (1 - cosOmega) / a0;
    _b2 = _b0;
    _a1 = -2 * cosOmega / a0;
    _a2 = (1 - alpha) / a0;
  }

  /// Retunes a high-pass in place, keeping the filter state.
  void setHighPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    _b0 = (1 + cosOmega) / 2 / a0;
    _b1 = -(1 + cosOmega) / a0;
    _b2 = _b0;
    _a1 = -2 * cosOmega / a0;
    _a2 = (1 - alpha) / a0;
  }

  /// Retunes a constant-peak-gain band-pass in place, keeping the filter state.
  void setBandPass(int sampleRate, double frequency, double q) {
    final omega = 2 * pi * frequency / sampleRate;
    final cosOmega = cos(omega);
    final alpha = sin(omega) / (2 * q);
    final a0 = 1 + alpha;
    _b0 = alpha / a0;
    _b1 = 0;
    _b2 = -alpha / a0;
    _a1 = -2 * cosOmega / a0;
    _a2 = (1 - alpha) / a0;
  }

  double process(double input) {
    final output = _b0 * input + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
    _x2 = _x1;
    _x1 = input;
    _y2 = _y1;
    _y1 = output;
    return output;
  }

  void reset() {
    _x1 = 0;
    _x2 = 0;
    _y1 = 0;
    _y2 = 0;
  }
}

/// The 300–2700 Hz audio passband of an SSB receiver (8th-order elliptic IF).
///
/// Unlike [SsbNoiseShaper] this filter has unity passband gain and no noise
/// calibration, so it can band-limit an arbitrary signal (for example incoming
/// speech or a frequency-shifted pile-up voice) without changing its level.
class SsbPassbandFilter {
  new({this.sampleRate = 24000})
    : _ifFilter = SsbEllipticIfFilter(
        passband: SsbIfPassband(sampleRate: sampleRate),
      );

  final int sampleRate;
  final SsbEllipticIfFilter _ifFilter;

  double process(double input) => _ifFilter.process(input);

  void reset() => _ifFilter.reset();
}

/// Shapes uniform white noise into the 300–2700 Hz elliptic IF passband of an
/// SSB receiver.
///
/// Shares the exact same 8th-order elliptic bandpass filter as the receiver
/// noise bed so in-signal SNR noise has the identical crystal/DSP colour.
///
/// The output is normalised so that its RMS equals the RMS that the in-band
/// part of the same full-band white noise had (flat spectrum, uniform on
/// [-1, 1]). A given `snrNoiseDb` therefore keeps the same effective SNR in the
/// passband even though the out-of-band hiss is gone.
class SsbNoiseShaper {
  new({this.sampleRate = 24000})
    : _ifFilter = SsbEllipticIfFilter(
        passband: SsbIfPassband(sampleRate: sampleRate),
      ) {
    // RMS of uniform white on [-1, 1], reduced by the fraction of its power
    // that lies inside the passband.
    _inBandWhiteRms =
        0.5773502691896258 * sqrt((highHz - lowHz) / (sampleRate / 2));
    _gain = _calibrate();
  }

  /// Flat part of the emulated SSB audio passband.
  static const double lowHz = 300;
  static const double highHz = 2700;

  final int sampleRate;
  final SsbEllipticIfFilter _ifFilter;
  late final double _gain;
  late final double _inBandWhiteRms;

  /// RMS of the shaper's output when fed uniform white noise on [-1, 1].
  ///
  /// Callers that want an absolute noise RMS multiply the shaped white noise by
  /// `targetRms / inBandWhiteRms`.
  double get inBandWhiteRms => _inBandWhiteRms;

  /// Feeds one white sample (typically in [-1, 1]) through the passband.
  double process(double white) => _filter(white) * _gain;

  /// Clears the filter state; the caller normally keeps the state running so
  /// the shaped noise is continuous across clips.
  void reset() => _ifFilter.reset();

  double _filter(double white) => _ifFilter.process(white);

  /// Measures the cascade's noise gain and returns the scale that restores the
  /// in-band RMS of full-band white noise. Uses its own fixed-seed generator so
  /// it never disturbs the session's audio sequence.
  ///
  /// The passband and sample rate fully determine the result, so it is cached
  /// across shapers: a session used to repeat the 26k-sample probe on every
  /// new `SsbChannelSession`, which is pure startup latency.
  double _calibrate() {
    final key =
        '$sampleRate|${lowHz.toStringAsFixed(2)}|${highHz.toStringAsFixed(2)}';
    final cached = _gainCache[key];
    if (cached != null) {
      return cached;
    }
    // Pre-measured constant for the standard 24 kHz 300–2700 Hz passband: the
    // probe is pure deterministic DSP, so a first session does not need to run
    // the 26k-sample calibration again (design §2.1.4).
    final preset = _presetsEnabled ? _gainPresets[key] : null;
    if (preset != null) {
      _gainCache[key] = preset;
      return preset;
    }

    const warmup = 2048;
    const samples = 24000;
    final probe = _ifFilter.clone();
    final random = Random(_calibrationSeed);
    for (var index = 0; index < warmup; index++) {
      probe.process(random.nextDouble() * 2 - 1);
    }
    var sumSquares = 0.0;
    for (var index = 0; index < samples; index++) {
      final value = probe.process(random.nextDouble() * 2 - 1);
      sumSquares += value * value;
    }
    final rms = sqrt(sumSquares / samples);
    final gain = rms == 0 ? 1.0 : _inBandWhiteRms / rms;
    _gainCache[key] = gain;
    return gain;
  }

  static const int _calibrationSeed = 0x5D5B;

  /// Pre-measured white-noise gain for the standard production passband.
  ///
  /// Cross-checked against a live [_calibrate] run by
  /// `test/audio/calibration_presets_test.dart` (tolerance `1e-6`).
  static const Map<String, double> _gainPresets = <String, double>{
    '24000|300.00|2700.00': 1.0015262610542366,
  };

  static bool _presetsEnabled = true;

  /// Gain resolved for this shaper, for the preset accuracy test.
  double get debugGain => _gain;

  static void debugSetPresetsEnabled({required bool enabled}) {
    if (_presetsEnabled != enabled) {
      _presetsEnabled = enabled;
    }
  }

  static void debugClearGainCache() {
    _gainCache.clear();
  }

  static final Map<String, double> _gainCache = <String, double>{};
}

/// Center and Q of the pile-up timbre tilt.
const double _tiltFrequencyHz = 1200;

const double _tiltQ = 0.8;

/// Applies a small peaking-EQ tilt to 16-bit mono PCM.
///
/// Pile-up uses this to make two stations with the same accent sound like two
/// different operators. The effect is deliberately mild: a few dB around
/// 1.2 kHz changes the timbre without making the letters harder to copy.
Uint8List applyTimbreTilt(
  Uint8List pcm, {
  required double gainDb,
  int sampleRate = 24000,
}) {
  final count = pcm.length ~/ 2;
  if (count == 0 || gainDb == 0) return Uint8List.fromList(pcm);

  final filter = Biquad.peaking(sampleRate, _tiltFrequencyHz, _tiltQ, gainDb);
  final input = ByteData.sublistView(pcm);
  final output = Uint8List(count * 2);
  final data = ByteData.sublistView(output);
  for (var index = 0; index < count; index++) {
    final sample = input.getInt16(index * 2, Endian.little) / 32768.0;
    final value = (filter.process(sample) * 32767).round().clamp(-32768, 32767);
    data.setInt16(index * 2, value, Endian.little);
  }
  return output;
}
