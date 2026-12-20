import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

const int _sampleRate = 24000;

void main() {
  test('noise bed generation is deterministic for a seed', () {
    const duration = Duration(seconds: 2);
    final first = generateNoiseBedPcm(seed: 42, duration: duration);
    final second = generateNoiseBedPcm(seed: 42, duration: duration);
    final other = generateNoiseBedPcm(seed: 43, duration: duration);

    expect(first, second);
    expect(first, isNot(equals(other)));
    expect(first.length, 2 * _sampleRate * 2); // 2 s of 16-bit mono
  });

  test('noise bed sits in the bright SSB audio passband', () {
    final pcm = _noiseBed(
      seed: 7,
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final low = _bandPower(pcm, 80, 200);
    final mid = _bandPower(pcm, 800, 1600);
    final upper = _bandPower(pcm, 1800, 2600);
    final high = _bandPower(pcm, 6000, 9000);

    // The 4th-order 400 Hz high-pass removes the old low rumble.
    expect(mid, greaterThan(low * 2));
    // The final 4th-order 2.7 kHz low-pass removes the out-of-band hiss.
    expect(mid, greaterThan(high * 4));
    // The passband stays broad and bright up to ~2700 Hz.
    expect(upper, greaterThan(mid / 6));

    final passband = _bandEnergy(pcm, 300, 2700);
    // 150–300 Hz leakage and the 2.7–3.5 kHz skirt stay well below the core.
    expect(_energyDb(pcm, 150, 300, passband), lessThan(-26.0));
    expect(_energyDb(pcm, 2700, 3500, passband), lessThan(-10.0));
    // Energy is centred on the 800–1800 Hz speech region rather than the old
    // 300–900 Hz carriage rumble.
    expect(
      _energyDb(pcm, 800, 1800, passband),
      greaterThan(_energyDb(pcm, 300, 500, passband) + 4.0),
    );
  });

  test('noise bed loop seam is continuous', () {
    final pcm = _noiseBed(seed: 5, duration: const Duration(seconds: 2));
    final data = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    var meanStep = 0.0;
    for (var index = 1; index < count; index++) {
      meanStep +=
          (data.getInt16(index * 2, Endian.little) -
                  data.getInt16((index - 1) * 2, Endian.little))
              .abs();
    }
    meanStep /= count - 1;
    final seam =
        (data.getInt16(0, Endian.little) -
                data.getInt16((count - 1) * 2, Endian.little))
            .abs();
    expect(seam, lessThan(meanStep * 8));
  });

  test('QRN raises the crash peaks above the steady hiss', () {
    final quiet = _noiseBed(
      seed: 11,
      duration: const Duration(seconds: 4),
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final stormy = _noiseBed(
      seed: 11,
      duration: const Duration(seconds: 4),
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 2, peakDb: 24)),
    );
    expect(_peak(stormy), greaterThan(_peak(quiet)));

    // A crash should stand well above the floor, matching the design target
    // of at least 12 dB above the median hiss.
    final floor = _medianWindowRmsDb(stormy);
    final peakDb = 20 * log(_peak(stormy) / 32768) / ln10;
    expect(peakDb - floor, greaterThan(12.0));
  });

  test('difficulty events keep the steady floor within a few dB', () {
    final quietFloor = _medianWindowRmsDb(
      _noiseBed(
        seed: 41,
        layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
      ),
    );
    for (final difficulty in TrainingDifficulty.values) {
      final env = difficulty.resolve(TrainingMode.run).environment;
      final adjacent = env.adjacent;
      final bed = _noiseBed(
        seed: 41,
        layers: NoiseBedLayers(
          qrn: NoiseBedQrn(
            perSecond: env.qrn?.rate ?? 0,
            peakDb: env.qrn?.db ?? 0,
          ),
          interference: {
            if (env.qrm.beatWhistleDb != null || env.qrm.cwDb != null)
              NoiseInterference.heterodyneWhistle,
            if (env.qrm.offsetSpeechDb != null) NoiseInterference.mainsHum,
            if (env.qrm.rttyDb != null) NoiseInterference.digitalHash,
            if (adjacent != null) NoiseInterference.adjacentChannelBabble,
          },
          adjacentBabbleDb: adjacent?.splatterDb,
        ),
      );
      // The mean RMS is dominated by transient whistles, so the guard uses the
      // median 100 ms floor: that is what sets the usable SNR. The QRN/babble
      // energy caps still bound the long-term contribution.
      final increaseDb = (_medianWindowRmsDb(bed) - quietFloor).abs();
      expect(
        increaseDb,
        lessThan(3.0),
        reason: '${difficulty.id} should not swamp the calibrated hiss',
      );
    }
  });

  test('adjacent-channel babble adds a controlled layer', () {
    final quiet = _noiseBed(
      seed: 71,
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final babbled = _noiseBed(
      seed: 71,
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.adjacentChannelBabble},
        adjacentBabbleDb: -6,
      ),
    );
    final increaseDb = 20 * log(pcmRms(babbled) / pcmRms(quiet)) / ln10;
    expect(increaseDb, greaterThan(0.4));
    expect(increaseDb, lessThan(1.1));

    // The layer itself must sit at the requested level below the hiss and stay
    // below the speech reference, so it can never be copied as a station. The
    // 0.008 tolerance covers the final soft limiter, which trims the peakier
    // one-to-two-stream babble by a few tenths of a dB.
    final babbleOnly = sqrt(
      max(0, pcmRms(babbled) * pcmRms(babbled) - pcmRms(quiet) * pcmRms(quiet)),
    );
    expect(babbleOnly, closeTo(noiseBedReferenceRms * pow(10, -6 / 20), 0.008));
    expect(babbleOnly, lessThan(referenceSpeechRms));

    // It has to sit at the passband edges, where an adjacent QSO would land.
    // A louder copy makes the spectral shape easy to measure without changing
    // the production level. The low-side formants moved to 450–900 Hz, away
    // from the old 250–500 Hz engine-rumble region, and 1200–1900 Hz stays
    // much quieter than that edge.
    final loudBabbled = _noiseBed(
      seed: 71,
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.adjacentChannelBabble},
        adjacentBabbleDb: 6,
      ),
    );
    final lowEdge =
        _bandPower(loudBabbled, 450, 900) - _bandPower(quiet, 450, 900);
    final centre =
        _bandPower(loudBabbled, 1200, 1900) - _bandPower(quiet, 1200, 1900);
    expect(lowEdge, greaterThan(0));
    expect(lowEdge, greaterThan(centre * 5));
  });

  test('adjacent-channel babble is deterministic for a seed', () {
    const duration = Duration(seconds: 2);
    Uint8List generate(int seed) => generateNoiseBedPcm(
      seed: seed,
      duration: duration,
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.adjacentChannelBabble},
        adjacentBabbleDb: -8,
      ),
    );

    expect(generate(17), generate(17));
    expect(generate(17), isNot(equals(generate(18))));
  });

  test('adjacent-channel babble keeps the loop seam continuous', () {
    final pcm = _noiseBed(
      seed: 5,
      duration: const Duration(seconds: 2),
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.adjacentChannelBabble},
        adjacentBabbleDb: -6,
      ),
    );
    final data = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    var meanStep = 0.0;
    for (var index = 1; index < count; index++) {
      meanStep +=
          (data.getInt16(index * 2, Endian.little) -
                  data.getInt16((index - 1) * 2, Endian.little))
              .abs();
    }
    meanStep /= count - 1;
    final seam =
        (data.getInt16(0, Endian.little) -
                data.getInt16((count - 1) * 2, Endian.little))
            .abs();
    expect(seam, lessThan(meanStep * 8));
  });

  test('the generated hiss matches the level reference', () {
    // The difficulty bed gain is derived from this reference, so the quiet
    // floor must actually measure it.
    final pcm = _noiseBed(
      seed: 31,
      duration: const Duration(seconds: 4),
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final rms = pcmRms(pcm);
    expect(rms, closeTo(noiseBedReferenceRms, 0.005));
  });

  test('the hiss floor does not drop when QRN gets stronger', () {
    // The generator normalises the hiss before adding events, so a storm must
    // not be cancelled by turning the hiss down (the old bug).
    final quiet = _noiseBed(
      seed: 21,
      duration: const Duration(seconds: 4),
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final stormy = _noiseBed(
      seed: 21,
      duration: const Duration(seconds: 4),
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 3, peakDb: 24)),
    );
    expect(
      (_medianWindowRmsDb(quiet) - _medianWindowRmsDb(stormy)).abs(),
      lessThan(2.0),
    );
  });

  test('the hiss stays steady with organic drift and no rhythmic chugging', () {
    final pcm = _noiseBed(
      seed: 7,
      layers: const NoiseBedLayers(qrn: NoiseBedQrn(perSecond: 0)),
    );
    final windows = _windowRmsDb(pcm);
    final trough = windows.reduce(min);
    final crest = windows.reduce(max);
    // Real HF SSB hiss has subtle organic drift rather than a dead flat tone
    // or a 6 dB rhythmic pump.
    expect(crest - trough, greaterThan(0.8));
    expect(crest - trough, lessThan(4.5));

    // A one-second envelope must stay tight to prevent slow carriage sway.
    final longWindows = _windowRmsDb(pcm, windowMs: 1000);
    expect(longWindows.reduce(max) - longWindows.reduce(min), lessThan(3.0));

    // No periodic chugging (such as the old 3/6 Hz shared-phase LFO) may sit
    // in the 0.5–8 Hz modulation band.
    expect(_peakModulationDb(pcm, 0.5, 8), lessThan(0.5));
  });

  test(
    'heterodyne carriers are audible and pitch-stable without whistling',
    () {
      final pcm = _noiseBed(
        seed: 7,
        layers: const NoiseBedLayers(
          qrn: NoiseBedQrn(perSecond: 0),
          interference: {NoiseInterference.heterodyneWhistle},
        ),
      );
      final slices = _strongToneSlices(pcm);
      // Multiple active 0.5 s carrier slices across a 24 s loop keep the HF
      // "哔~" presence clear instead of diluted to a single rare tone.
      expect(slices.length, greaterThanOrEqualTo(4));

      // Consecutive active slices belonging to the same carrier must hold a
      // rock-steady electronic pitch (no +/-10-20 Hz human-whistling vibrato).
      var consecutivePairs = 0;
      for (var i = 1; i < slices.length; i++) {
        if (slices[i].sliceIndex == slices[i - 1].sliceIndex + 1) {
          consecutivePairs++;
          expect(
            (slices[i].peakHz - slices[i - 1].peakHz).abs(),
            lessThanOrEqualTo(4.0),
            reason:
                'carrier at slice ${slices[i].sliceIndex} drifted from '
                '${slices[i - 1].peakHz} Hz to ${slices[i].peakHz} Hz',
          );
        }
      }
      expect(consecutivePairs, greaterThanOrEqualTo(2));
    },
  );

  test('adjacent-channel babble has no narrowband whistling peaks', () {
    final pcm = _noiseBed(
      seed: 7,
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.adjacentChannelBabble},
        adjacentBabbleDb: -8,
      ),
    );
    expect(_narrowPeakDb(pcm, 250, 2700), lessThan(6.0));
  });

  test('electrical hum has no stable narrowband pitch', () {
    final pcm = _noiseBed(
      seed: 7,
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 0),
        interference: {NoiseInterference.mainsHum},
      ),
    );
    // The old 100/120 Hz harmonic ladder showed as evenly spaced, high-Q
    // peaks. The replacement is band-limited noise, so no 20 Hz bin in the
    // passband may stand more than 8 dB above its local median.
    expect(_narrowPeakDb(pcm, 250, 2700), lessThan(8.0));
  });

  test('QRN events arrive irregularly', () {
    final pcm = _noiseBed(
      seed: 7,
      duration: const Duration(seconds: 48),
      layers: const NoiseBedLayers(
        qrn: NoiseBedQrn(perSecond: 2.5, peakDb: 24),
      ),
    );
    final result = _interArrivalCv(pcm);
    expect(result.count, greaterThan(40));
    // A Poisson storm has a coefficient of variation near 1; a 48 s sample
    // reduces finite-sample variance while still proving irregularity.
    expect(result.cv, greaterThan(0.9));
  });

  test('24 s bed generation stays within the preview budget', () {
    final watch = Stopwatch()..start();
    generateNoiseBedPcm(seed: 99);
    watch.stop();
    // Generous VM/JIT guard. The design's ~200 ms Web target is recorded by
    // tool/noise_bed_preview.dart, which cannot run inside the test harness.
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });

  test('startPlay starts the bed and stopPlay stops it', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: _FakeNoiseBedRenderer()),
    );
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
      volume: 1,
    );

    player.setTrainingProfile(profile);
    await player.startPlay();
    await pumpEventQueue();

    expect(engine.startNoiseBedCalls, 1);
    expect(engine.noiseBedPcm, isNotNull);
    expect(engine.noiseBedVolume, closeTo(profile.bedVolume, 1e-6));

    player.stopPlay();
    expect(engine.stopNoiseBedCalls, greaterThanOrEqualTo(1));
  });

  test('the bed stays outside the segment queue', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: _FakeNoiseBedRenderer()),
    );
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.advanced,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
      volume: 1,
    );

    player.setTrainingProfile(profile);
    await player.startPlay();
    await pumpEventQueue();

    expect(player.isPlaying(), isFalse);
    expect(engine.segments, isEmpty);
  });

  test('pause and resume keep the bed and the active segment', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: _FakeNoiseBedRenderer()),
    );
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
      volume: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();
    await pumpEventQueue();
    player
      ..addAudioData(Uint8List(16))
      ..pause();
    expect(player.isPaused, isTrue);
    expect(engine.noiseBedPaused, isTrue);
    expect(engine.segments.single.paused, isTrue);

    player.resume();
    expect(player.isPaused, isFalse);
    expect(engine.noiseBedPaused, isFalse);
    expect(engine.segments.single.paused, isFalse);
    expect(engine.startNoiseBedCalls, 1);
  });

  test('a received signal keeps the floor steady, then releases it', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: _FakeNoiseBedRenderer()),
    );
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
      volume: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();
    await pumpEventQueue();

    final expectedBedVolume = engine.noiseBedVolume;
    expect(expectedBedVolume, greaterThan(0));

    player.addAudioData(Uint8List(16));
    // No AGC ducking on receive: signal and noise are reduced together in a
    // real receiver, so the SNR must not jump when a station speaks. The bed
    // is explicitly restored in case our own transmission had muted it.
    expect(engine.bedFades, isNotEmpty);
    expect(engine.bedFades.last.volume, closeTo(expectedBedVolume, 1e-9));

    engine.segments.single.finish();
    await pumpEventQueue();
    expect(engine.bedFades.last.volume, closeTo(expectedBedVolume, 1e-9));
  });

  test('an own transmission mutes the bed', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: _FakeNoiseBedRenderer()),
    );
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.advanced,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 1),
      volume: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();
    await pumpEventQueue();

    player.addAudioData(
      Uint8List(16),
      clip: const AudioClipOptions(isMyAudio: true),
    );
    expect(engine.bedFades.last.volume, 0.0);
  });
}

/// Deterministic, read-only noise beds, shared across assertions.
///
/// Identical seed, duration, sample rate and layer inputs may be generated
/// once because every assertion only reads the PCM. The determinism, seed
/// comparison, 48 s distribution and generation-budget checks call
/// [generateNoiseBedPcm] directly so they always generate fresh data.
final Map<String, Uint8List> _noiseBedCache = <String, Uint8List>{};

Uint8List _noiseBed({
  required int seed,
  Duration duration = const Duration(seconds: 24),
  NoiseBedLayers layers = const NoiseBedLayers(),
}) {
  final interference = layers.interference.map((layer) => layer.name).toList()
    ..sort();
  final key = <Object?>[
    seed,
    duration.inMicroseconds,
    layers.sampleRate,
    layers.qrn.perSecond,
    layers.qrn.peakDb,
    interference.join(','),
    layers.adjacentBabbleDb,
  ].join('|');
  return _noiseBedCache.putIfAbsent(
    key,
    () => generateNoiseBedPcm(seed: seed, duration: duration, layers: layers),
  );
}

List<double> _windowRmsDb(Uint8List pcm, {int windowMs = 100}) {
  final count = pcm.length ~/ 2;
  final window = _sampleRate * windowMs ~/ 1000;
  final data = ByteData.sublistView(pcm);
  final values = <double>[];
  for (var start = window; start + window <= count - window; start += window) {
    var sumSquares = 0.0;
    for (var index = start; index < start + window; index++) {
      final value = data.getInt16(index * 2, Endian.little) / 32768.0;
      sumSquares += value * value;
    }
    final rms = sqrt(sumSquares / window);
    values.add(20 * log(max(rms, 1e-9)) / ln10);
  }
  return values;
}

double _medianWindowRmsDb(Uint8List pcm, {int windowMs = 100}) {
  final values = _windowRmsDb(pcm, windowMs: windowMs)..sort();
  return values[values.length ~/ 2];
}

double _peak(Uint8List pcm) {
  final data = ByteData.sublistView(pcm);
  var peak = 0;
  for (var index = 0; index < pcm.length ~/ 2; index++) {
    final value = data.getInt16(index * 2, Endian.little).abs();
    if (value > peak) peak = value;
  }
  return peak.toDouble();
}

/// Average Goertzel power across several frequencies inside a band, which is
/// enough to compare the shaped noise spectrum without pulling in an FFT.
///
/// Every band runs all 24 frequencies in one pass over the samples:
/// each sample is read once and the independent recurrences advance
/// side by side. The previous version walked the whole PCM once per
/// frequency (24x the reads and a serial dependency chain); the arithmetic
/// and the returned value are the same.
double _bandPower(Uint8List pcm, double lowHz, double highHz) {
  const steps = 24;
  final samples = Int16List.sublistView(pcm);
  final coefficients = Float64List(steps);
  for (var step = 0; step < steps; step++) {
    final frequency = lowHz + (highHz - lowHz) * step / (steps - 1);
    final normalized = frequency / _sampleRate;
    coefficients[step] = 2 * cos(2 * pi * normalized);
  }
  final s1 = Float64List(steps);
  final s2 = Float64List(steps);
  for (var index = 0; index < samples.length; index++) {
    final sample = samples[index].toDouble();
    for (var step = 0; step < steps; step++) {
      final coefficient = coefficients[step];
      final next = sample + coefficient * s1[step] - s2[step];
      s2[step] = s1[step];
      s1[step] = next;
    }
  }
  var total = 0.0;
  for (var step = 0; step < steps; step++) {
    total +=
        s1[step] * s1[step] +
        s2[step] * s2[step] -
        coefficients[step] * s1[step] * s2[step];
  }
  return total / steps;
}

double _goertzel(ByteData data, int count, double normalizedFrequency) {
  final omega = 2 * pi * normalizedFrequency;
  final coefficient = 2 * cos(omega);
  var s1 = 0.0;
  var s2 = 0.0;
  for (var index = 0; index < count; index++) {
    final s0 = data.getInt16(index * 2, Endian.little) + coefficient * s1 - s2;
    s2 = s1;
    s1 = s0;
  }
  return s1 * s1 + s2 * s2 - coefficient * s1 * s2;
}

/// Integrated energy in a band: average PSD times bandwidth.
double _bandEnergy(Uint8List pcm, double lowHz, double highHz) =>
    _bandPower(pcm, lowHz, highHz) * (highHz - lowHz);

double _energyDb(
  Uint8List pcm,
  double lowHz,
  double highHz,
  double reference,
) => 10 * log(_bandEnergy(pcm, lowHz, highHz) / reference) / ln10;

/// Peak sinusoidal modulation amplitude (in dB) of the 50 ms RMS envelope
/// across `[lowHz, highHz]`. Used to assert there is no periodic chugging.
double _peakModulationDb(Uint8List pcm, double lowHz, double highHz) {
  const windowMs = 50;
  final count = pcm.length ~/ 2;
  const window = _sampleRate * windowMs ~/ 1000;
  final data = ByteData.sublistView(pcm);
  final series = <double>[];
  for (var start = 0; start + window <= count; start += window) {
    var sumSquares = 0.0;
    for (var index = start; index < start + window; index++) {
      final value = data.getInt16(index * 2, Endian.little) / 32768.0;
      sumSquares += value * value;
    }
    series.add(10 * log(max(sumSquares / window, 1e-18)) / ln10);
  }
  final mean = series.reduce((a, b) => a + b) / series.length;
  final detrended = series.map((value) => value - mean).toList();
  const seriesRate = _sampleRate / window;
  final n = detrended.length;
  var peakAmplitudeDb = 0.0;
  for (var freq = lowHz; freq <= highHz + 1e-9; freq += 0.25) {
    final power = _seriesGoertzel(detrended, freq / seriesRate);
    final amplitudeDb = 2 * sqrt(max(0.0, power)) / n;
    if (amplitudeDb > peakAmplitudeDb) peakAmplitudeDb = amplitudeDb;
  }
  return peakAmplitudeDb;
}

/// Scans 0.5 s slices for strong narrowband heterodyne tones (> 18 dB above
/// local passband noise) and returns each active slice's index and refined peak
/// frequency to 1 Hz resolution.
List<({int sliceIndex, double peakHz})> _strongToneSlices(Uint8List pcm) {
  const sliceSamples = _sampleRate ~/ 2;
  final totalSamples = pcm.length ~/ 2;
  final sliceCount = totalSamples ~/ sliceSamples;
  final results = <({int sliceIndex, double peakHz})>[];

  for (var slice = 0; slice < sliceCount; slice++) {
    final byteStart = slice * sliceSamples * 2;
    final sub = ByteData.sublistView(
      pcm,
      byteStart,
      byteStart + sliceSamples * 2,
    );
    // Coarse 20 Hz scan across 600–2200 Hz.
    final powers = <double>[];
    final freqs = <double>[];
    for (var hz = 600.0; hz <= 2200.0; hz += 20.0) {
      freqs.add(hz);
      powers.add(_goertzel(sub, sliceSamples, hz / _sampleRate));
    }
    final sorted = List<double>.from(powers)..sort();
    final median = sorted[sorted.length ~/ 2];
    var bestIdx = 0;
    for (var i = 1; i < powers.length; i++) {
      if (powers[i] > powers[bestIdx]) bestIdx = i;
    }
    // Fine 2 Hz refinement around the coarse winner.
    final coarseHz = freqs[bestIdx];
    var bestHz = coarseHz;
    var bestPower = powers[bestIdx];
    for (var hz = coarseHz - 20.0; hz <= coarseHz + 20.0; hz += 2.0) {
      final p = _goertzel(sub, sliceSamples, hz / _sampleRate);
      if (p > bestPower) {
        bestPower = p;
        bestHz = hz;
      }
    }
    final prominenceDb = 10 * log(bestPower / max(median, 1e-18)) / ln10;
    if (prominenceDb > 18.0) {
      results.add((sliceIndex: slice, peakHz: bestHz));
    }
  }
  return results;
}

double _seriesGoertzel(List<double> values, double normalizedFrequency) {
  final omega = 2 * pi * normalizedFrequency;
  final coefficient = 2 * cos(omega);
  var s1 = 0.0;
  var s2 = 0.0;
  for (final value in values) {
    final s0 = value + coefficient * s1 - s2;
    s2 = s1;
    s1 = s0;
  }
  return s1 * s1 + s2 * s2 - coefficient * s1 * s2;
}

/// Largest 20 Hz bin above its local (±160 Hz) median, in dB.
double _narrowPeakDb(Uint8List pcm, double lowHz, double highHz) {
  const binHz = 20.0;
  final bins = <double>[];
  for (var start = lowHz; start + binHz <= highHz; start += binHz) {
    bins.add(_bandPower(pcm, start, start + binHz));
  }
  var maxRatio = 0.0;
  const halfBins = 8;
  for (var index = 0; index < bins.length; index++) {
    final from = max(0, index - halfBins);
    final to = min(bins.length, index + halfBins + 1);
    final neighbours = bins.sublist(from, to)..sort();
    final median = neighbours[neighbours.length ~/ 2];
    final ratio = bins[index] / median;
    if (ratio > maxRatio) maxRatio = ratio;
  }
  return 10 * log(maxRatio) / ln10;
}

/// Coefficient of variation of burst start intervals, using 5 ms windows and
/// a Schmitt-style peak picker so one storm cluster still yields one event per
/// crash.
({double cv, int count}) _interArrivalCv(
  Uint8List pcm, {
  int windowMs = 5,
  double thresholdDb = 6,
  int minDistanceWindows = 5,
}) {
  final values = _windowRmsDb(pcm, windowMs: windowMs);
  final sorted = List<double>.from(values)..sort();
  final floor = sorted[sorted.length ~/ 2];
  final peaks = <int>[];
  for (var index = 1; index < values.length - 1; index++) {
    if (values[index] - floor < thresholdDb) continue;
    if (values[index] < values[index - 1] ||
        values[index] < values[index + 1]) {
      continue;
    }
    if (peaks.isNotEmpty && index - peaks.last < minDistanceWindows) {
      if (values[index] > values[peaks.last]) {
        peaks[peaks.length - 1] = index;
      }
      continue;
    }
    peaks.add(index);
  }
  if (peaks.length < 3) return (cv: 0, count: peaks.length);
  final intervals = <double>[
    for (var index = 1; index < peaks.length; index++)
      (peaks[index] - peaks[index - 1]).toDouble(),
  ];
  final mean = intervals.reduce((a, b) => a + b) / intervals.length;
  var variance = 0.0;
  for (final value in intervals) {
    variance += (value - mean) * (value - mean);
  }
  variance /= intervals.length;
  return (cv: sqrt(variance) / mean, count: peaks.length);
}

class _FakeNoiseBedRenderer implements NoiseBedRenderer {
  @override
  bool get rendersOffMainThread => false;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) async => NoiseBedRenderResult(
    pcm: Uint8List(4800),
    rms: noiseBedReferenceRms,
    offMainThread: false,
  );
}

class _FakeNoiseEngine implements AudioEngine {
  final List<_FakeSegment> segments = <_FakeSegment>[];
  Uint8List? noiseBedPcm;
  double noiseBedVolume = 0;
  int startNoiseBedCalls = 0;
  int stopNoiseBedCalls = 0;
  final List<({double volume, Duration time})> bedFades = [];

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final segment = _FakeSegment();
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async {
    startNoiseBedCalls++;
    noiseBedPcm = pcm;
    noiseBedVolume = volume;
    return true;
  }

  @override
  void setNoiseBedVolume(double volume) {
    noiseBedVolume = volume;
  }

  bool noiseBedPaused = false;

  @override
  void setNoiseBedPaused({required bool paused}) {
    noiseBedPaused = paused;
  }

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    noiseBedVolume = volume;
    bedFades.add((volume: volume, time: time));
  }

  @override
  Future<void> stopNoiseBed() async {
    stopNoiseBedCalls++;
  }
}

class _FakeSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  @override
  Stream<void> get finished => _finished.stream;

  @override
  bool get hasVoice => true;

  bool paused = false;

  @override
  void start() {}

  @override
  void pause() {
    paused = true;
  }

  @override
  void resume() {
    paused = false;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }
}
