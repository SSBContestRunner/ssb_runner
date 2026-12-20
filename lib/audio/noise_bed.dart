import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

/// Extra interference layers that can be mixed into the receiver floor.
///
/// Every layer is synthesised deterministically from the session seed in
/// complex baseband and passed through the shared 8th-order Elliptic SSB IF
/// bandpass filter (300–2700 Hz).
enum NoiseInterference {
  /// Crystal-stable heterodyne carrier beat and distant intermittent CW bleed.
  heterodyneWhistle,

  /// Co-channel / off-frequency unintelligible SSB voice QRM (formant
  /// synthesis shifted off-carrier so it never exposes a copyable callsign).
  mainsHum,

  /// Intermittent 45.45-baud 170 Hz-shift RTTY/FSK QRM (advanced difficulty).
  digitalHash,

  /// Adjacent-channel SSB chatter + filter-skirt leak + envelope-gated
  /// broadband splatter.
  adjacentChannelBabble,
}

/// Post-IF RMS of the white-noise hiss floor alone, before QRN and interference
/// layers are added.
///
/// `TrainingDifficulty.noiseBedGain` is derived from this reference so the
/// calibrated SNR stays exact across difficulties and user volumes.
const double noiseBedReferenceRms = 0.12;

/// Atmospheric crackle settings of one noise bed.
class NoiseBedQrn {
  const new({this.perSecond = 0.35, this.peakDb = 18});

  /// Mean sferic arrivals per second.
  final double perSecond;

  /// Peak level of the loudest sferics, in dB relative to the noise floor.
  final double peakDb;
}

/// Which interference layers a noise bed contains and how loud they are.
class NoiseBedLayers {
  const new({
    this.sampleRate = 24000,
    this.qrn = const NoiseBedQrn(),
    this.interference = const <NoiseInterference>{},
    this.adjacentBabbleDb,
  });

  /// PCM sample rate of the rendered bed, in Hz.
  final int sampleRate;

  /// Atmospheric crackle settings.
  final NoiseBedQrn qrn;

  /// Man-made layers mixed on top of the floor.
  final Set<NoiseInterference> interference;

  /// Level of the adjacent-channel babble; required for that layer to appear.
  final double? adjacentBabbleDb;
}

/// Generates a loopable 24 kHz mono PCM16 HF SSB receiver noise & interference
/// bed using the complex-baseband + 8th-order Elliptic IF simulator.
///
/// Mirrors the physical architecture of `debug/ssb_noise_sim/ssb_noise_sim.py`:
/// 1. Complex Gaussian white noise floor calibrated so post-IF audio RMS equals
///    [noiseBedReferenceRms].
/// 2. Poisson-arriving heavy-tailed lognormal sferics (QRN) through dual-pole
///    exponential decay (`tau_fast = 2.2 ms`, `tau_slow = 10 ms`).
/// 3. Crystal-stable heterodyne beat + intermittent 4 ms-edged Morse CW QRM.
/// 4. Intermittent 45.45-baud 2-FSK RTTY QRM (when [NoiseInterference.digitalHash]
///    is enabled).
/// 5. Unintelligible off-frequency formant voice QRM + adjacent-channel SSB
///    voice leak & envelope-gated splatter.
/// 6. Shared 8th-order Elliptic IF bandpass filter (300–2700 Hz, 0.2 dB ripple,
///    60 dB stopband) + product detector + 200 ms equal-power seam crossfade +
///    ceiling-aware `tanh` soft limiter.
Uint8List generateNoiseBedPcm({
  required int seed,
  Duration duration = const Duration(seconds: 24),
  NoiseBedLayers layers = const NoiseBedLayers(),
}) {
  final config = _noiseBedConfig(seed, layers);
  return SsbBasebandSimulator(config).renderLoopPcm(duration);
}

SsbSimConfig _noiseBedConfig(int seed, NoiseBedLayers layers) {
  final carriers = _carrierPlan(math.Random(seed ^ 0x55B0));
  final qrn = _qrnLevels(layers.qrn);
  return SsbSimConfig(
    receiver: SsbReceiverConfig(
      session: SsbSessionConfig(sampleRate: layers.sampleRate, seed: seed),
      // Legacy noise bed keeps the original shared random stream.
      randomStreamVersion: ssbLegacyRandomStreamVersion,
    ),
    qrn: SsbQrnConfig(
      sferic: SsbSfericConfig(db: qrn.db, rate: qrn.rate),
    ),
    qrm: _qrmFor(layers, carriers),
    output: _outputFor(layers, carriers.adjOffsetHz),
  );
}

/// Random carrier placement: derived per session inside the passband without
/// letting the CW and heterodyne tones collide.
({
  double hetFreqHz,
  double cwFreqHz,
  double cwWpm,
  double voiceOffsetHz,
  double adjOffsetHz,
})
_carrierPlan(math.Random random) {
  final hetFreqHz = 780.0 + random.nextDouble() * 560.0;
  var cwFreqHz = 580.0 + random.nextDouble() * 260.0;
  if ((cwFreqHz - hetFreqHz).abs() < 120.0) {
    cwFreqHz = hetFreqHz > 1000.0 ? hetFreqHz - 220.0 : hetFreqHz + 220.0;
  }
  final cwWpm = 18.0 + random.nextDouble() * 7.0;
  final voiceSign = random.nextBool() ? 1.0 : -1.0;
  final voiceOffsetHz = voiceSign * (130.0 + random.nextDouble() * 90.0);
  final adjOffsetHz = 3800.0 + random.nextDouble() * 600.0;
  return (
    hetFreqHz: hetFreqHz,
    cwFreqHz: cwFreqHz,
    cwWpm: cwWpm,
    voiceOffsetHz: voiceOffsetHz,
    adjOffsetHz: adjOffsetHz,
  );
}

({double db, double rate}) _qrnLevels(NoiseBedQrn qrn) {
  if (qrn.perSecond <= 0) {
    return (db: ssbLayerOffDb, rate: 0.0);
  }
  return (
    db: ((qrn.peakDb - 18.0) * 0.45).clamp(-6.0, 3.0),
    rate: (qrn.perSecond * 1.6).clamp(1.2, 6.0),
  );
}

SsbQrmConfig _qrmFor(
  NoiseBedLayers layers,
  ({
    double hetFreqHz,
    double cwFreqHz,
    double cwWpm,
    double voiceOffsetHz,
    double adjOffsetHz,
  })
  carriers,
) => SsbQrmConfig(
  cw: SsbCwQrmConfig(freqHz: carriers.cwFreqHz, wpm: carriers.cwWpm),
  heterodyne: SsbHeterodyneConfig(
    db: _layerLevel(layers, NoiseInterference.heterodyneWhistle, -6),
    freqHz: carriers.hetFreqHz,
  ),
  rtty: SsbRttyQrmConfig(
    db: _layerLevel(layers, NoiseInterference.digitalHash, -5.5),
  ),
  voice: SsbVoiceQrmConfig(
    db: _layerLevel(layers, NoiseInterference.mainsHum, -4.5),
    offsetHz: carriers.voiceOffsetHz,
  ),
);

double _layerLevel(
  NoiseBedLayers layers,
  NoiseInterference layer,
  double levelDb,
) => layers.interference.contains(layer) ? levelDb : ssbLayerOffDb;

SsbOutputConfig _outputFor(NoiseBedLayers layers, double adjOffsetHz) {
  final babbleDb = layers.adjacentBabbleDb;
  final wanted = layers.interference.contains(
    NoiseInterference.adjacentChannelBabble,
  );
  if (babbleDb == null || !wanted) {
    return SsbOutputConfig(
      adjacent: SsbAdjacentQrmConfig(offsetHz: adjOffsetHz),
    );
  }
  return SsbOutputConfig(
    adjacent: SsbAdjacentQrmConfig(
      db: 30,
      offsetHz: adjOffsetHz,
      leakDb: (30 - babbleDb).clamp(18, 48),
    ),
    guard: SsbOutputGuardConfig(
      splatterDb: (babbleDb - 4.0).clamp(-14.0, -5.0),
    ),
  );
}
