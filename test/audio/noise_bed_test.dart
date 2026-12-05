import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/training/training_profile.dart';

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
    final pcm = generateNoiseBedPcm(
      seed: 7,
      duration: const Duration(seconds: 2),
      qrnPerSecond: 0,
    );
    final low = _bandPower(pcm, 80, 200);
    final mid = _bandPower(pcm, 800, 1600);
    final upper = _bandPower(pcm, 1800, 2600);
    final high = _bandPower(pcm, 6000, 9000);

    // 2nd-order high-pass removes the rumble the old one-pole low-pass left.
    expect(mid, greaterThan(low * 2));
    // 4th-order low-pass removes the hiss above the SSB filter.
    expect(mid, greaterThan(high * 4));
    // The passband stays broad and bright up to ~2700 Hz.
    expect(upper, greaterThan(mid / 6));
  });

  test('noise bed loop seam is continuous', () {
    final pcm = generateNoiseBedPcm(
      seed: 5,
      duration: const Duration(seconds: 2),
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
    meanStep /= (count - 1);
    final seam =
        (data.getInt16(0, Endian.little) -
                data.getInt16((count - 1) * 2, Endian.little))
            .abs();
    expect(seam, lessThan(meanStep * 8));
  });

  test('QRN raises the crash peaks above the steady hiss', () {
    final quiet = generateNoiseBedPcm(
      seed: 11,
      duration: const Duration(seconds: 4),
      qrnPerSecond: 0,
    );
    final stormy = generateNoiseBedPcm(
      seed: 11,
      duration: const Duration(seconds: 4),
      qrnPerSecond: 2,
      qrnPeakDb: 24,
    );
    expect(_peak(stormy), greaterThan(_peak(quiet)));

    // A crash should stand well above the floor, matching the design target
    // of at least 12 dB above the median hiss.
    final floor = _medianWindowRmsDb(stormy);
    final peakDb = 20 * log(_peak(stormy) / 32768) / ln10;
    expect(peakDb - floor, greaterThan(12.0));
  });

  test('difficulty events keep the total floor within a few dB', () {
    final quiet = pcmRms(
      generateNoiseBedPcm(
        seed: 41,
        duration: const Duration(seconds: 8),
        qrnPerSecond: 0,
      ),
    );
    for (final difficulty in TrainingDifficulty.values) {
      final bed = generateNoiseBedPcm(
        seed: 41,
        duration: const Duration(seconds: 8),
        qrnPerSecond: difficulty.qrnRate,
        qrnPeakDb: difficulty.qrnPeakDb,
        interference: difficulty.interference,
        adjacentBabbleDb: difficulty.adjacentBabbleDb,
      );
      final increaseDb = 20 * log(pcmRms(bed) / quiet) / ln10;
      expect(
        increaseDb,
        lessThan(3.0),
        reason: '${difficulty.id} should not swamp the calibrated hiss',
      );
    }
  });

  test('adjacent-channel babble adds a controlled layer', () {
    const duration = Duration(seconds: 4);
    final quiet = generateNoiseBedPcm(
      seed: 71,
      duration: duration,
      qrnPerSecond: 0,
    );
    final babbled = generateNoiseBedPcm(
      seed: 71,
      duration: duration,
      qrnPerSecond: 0,
      interference: const {NoiseInterference.adjacentChannelBabble},
      adjacentBabbleDb: -6,
    );
    final increaseDb = 20 * log(pcmRms(babbled) / pcmRms(quiet)) / ln10;
    expect(increaseDb, greaterThan(0.4));
    expect(increaseDb, lessThan(1.1));

    // The layer itself must sit at the requested level below the hiss and stay
    // below the speech reference, so it can never be copied as a station.
    final babbleOnly = sqrt(
      max(0, pcmRms(babbled) * pcmRms(babbled) - pcmRms(quiet) * pcmRms(quiet)),
    );
    expect(babbleOnly, closeTo(noiseBedReferenceRms * pow(10, -6 / 20), 0.004));
    expect(babbleOnly, lessThan(referenceSpeechRms));

    // It has to sit at the passband edges, where an adjacent QSO would land.
    final lowRatio =
        _bandPower(babbled, 250, 500) / _bandPower(quiet, 250, 500);
    final midRatio =
        _bandPower(babbled, 900, 1500) / _bandPower(quiet, 900, 1500);
    expect(lowRatio, greaterThan(midRatio));
  });

  test('adjacent-channel babble is deterministic for a seed', () {
    const duration = Duration(seconds: 2);
    Uint8List generate(int seed) => generateNoiseBedPcm(
      seed: seed,
      duration: duration,
      qrnPerSecond: 0,
      interference: const {NoiseInterference.adjacentChannelBabble},
      adjacentBabbleDb: -8,
    );

    expect(generate(17), generate(17));
    expect(generate(17), isNot(equals(generate(18))));
  });

  test('adjacent-channel babble keeps the loop seam continuous', () {
    final pcm = generateNoiseBedPcm(
      seed: 5,
      duration: const Duration(seconds: 2),
      qrnPerSecond: 0,
      interference: const {NoiseInterference.adjacentChannelBabble},
      adjacentBabbleDb: -6,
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
    meanStep /= (count - 1);
    final seam =
        (data.getInt16(0, Endian.little) -
                data.getInt16((count - 1) * 2, Endian.little))
            .abs();
    expect(seam, lessThan(meanStep * 8));
  });

  test('the generated hiss matches the level reference', () {
    // The difficulty bed gain is derived from this reference, so the quiet
    // floor must actually measure it.
    final pcm = generateNoiseBedPcm(
      seed: 31,
      duration: const Duration(seconds: 4),
      qrnPerSecond: 0,
    );
    final rms = pcmRms(pcm);
    expect(rms, closeTo(noiseBedReferenceRms, 0.005));
  });

  test('the hiss floor does not drop when QRN gets stronger', () {
    // The generator normalises the hiss before adding events, so a storm must
    // not be cancelled by turning the hiss down (the old bug).
    final quiet = generateNoiseBedPcm(
      seed: 21,
      duration: const Duration(seconds: 4),
      qrnPerSecond: 0,
    );
    final stormy = generateNoiseBedPcm(
      seed: 21,
      duration: const Duration(seconds: 4),
      qrnPerSecond: 3,
      qrnPeakDb: 24,
    );
    expect(
      (_medianWindowRmsDb(quiet) - _medianWindowRmsDb(stormy)).abs(),
      lessThan(2.0),
    );
  });

  test('the hiss breathes by at least 3 dB across 100 ms windows', () {
    final pcm = generateNoiseBedPcm(
      seed: 8,
      duration: const Duration(seconds: 8),
      qrnPerSecond: 0,
    );
    final windows = _windowRmsDb(pcm);
    final trough = windows.reduce(min);
    final crest = windows.reduce(max);
    // Design target: 4–6 dB peak-to-trough over 100 ms windows.
    expect(crest - trough, greaterThan(4.0));
  });

  test('startPlay starts the bed and stopPlay stops it', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(engine: engine);
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      volume: 1,
      questionSeed: 1,
      audioSeed: 1,
    );

    player.setTrainingProfile(profile);
    await player.startPlay();

    expect(engine.startNoiseBedCalls, 1);
    expect(
      engine.noiseBedVolume,
      closeTo(TrainingDifficulty.standard.noiseBedGain * profile.volume, 1e-9),
    );
    expect(engine.noiseBedPcm, isNotNull);

    player.stopPlay();
    expect(engine.stopNoiseBedCalls, greaterThanOrEqualTo(1));
  });

  test('the bed stays outside the segment queue', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(engine: engine);
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.advanced,
      volume: 1,
      questionSeed: 1,
      audioSeed: 1,
    );

    player.setTrainingProfile(profile);
    await player.startPlay();

    expect(player.isPlaying(), isFalse);
    expect(engine.segments, isEmpty);
  });

  test('pause and resume keep the bed and the active segment', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(engine: engine);
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      volume: 1,
      questionSeed: 1,
      audioSeed: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();
    player.addAudioData(Uint8List(16));

    player.pause();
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
    final player = AudioPlayer(engine: engine);
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      volume: 1,
      questionSeed: 1,
      audioSeed: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();

    player.addAudioData(Uint8List(16));
    // No AGC ducking on receive: signal and noise are reduced together in a
    // real receiver, so the SNR must not jump when a station speaks. The bed
    // is explicitly restored in case our own transmission had muted it.
    expect(engine.bedFades, isNotEmpty);
    expect(engine.bedFades.last.volume, closeTo(profile.bedVolume, 1e-9));

    engine.segments.single.finish();
    await pumpEventQueue();
    expect(engine.bedFades.last.volume, closeTo(profile.bedVolume, 1e-9));
  });

  test('an own transmission mutes the bed', () async {
    final engine = _FakeNoiseEngine();
    final player = AudioPlayer(engine: engine);
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.advanced,
      volume: 1,
      questionSeed: 1,
      audioSeed: 1,
    );
    player.setTrainingProfile(profile);
    await player.startPlay();

    player.addAudioData(Uint8List(16), isMyAudio: true);
    expect(engine.bedFades.last.volume, 0.0);
  });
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
  final values = _windowRmsDb(pcm, windowMs: windowMs);
  values.sort();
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
double _bandPower(Uint8List pcm, double lowHz, double highHz) {
  const steps = 24;
  final data = ByteData.sublistView(pcm);
  final count = pcm.length ~/ 2;
  var total = 0.0;
  for (var step = 0; step < steps; step++) {
    final frequency = lowHz + (highHz - lowHz) * step / (steps - 1);
    total += _goertzel(data, count, frequency / _sampleRate);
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
  void setNoiseBedPaused(bool paused) {
    noiseBedPaused = paused;
  }

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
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
