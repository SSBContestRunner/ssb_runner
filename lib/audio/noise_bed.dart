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
/// [TrainingDifficulty.noiseBedGain] is derived from this reference so the
/// calibrated SNR stays exact across difficulties and user volumes.
const double noiseBedReferenceRms = 0.12;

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
  int sampleRate = 24000,
  Duration duration = const Duration(seconds: 24),
  double qrnPerSecond = 0.35,
  double qrnPeakDb = 18,
  Set<NoiseInterference> interference = const <NoiseInterference>{},
  double? adjacentBabbleDb,
}) {
  final random = math.Random(seed ^ 0x55B0);

  // Derive realistic per-session carrier frequencies cleanly inside the
  // 300–2700 Hz passband without colliding CW and heterodyne tones.
  final hetFreqHz = 780.0 + random.nextDouble() * 560.0;
  var cwFreqHz = 580.0 + random.nextDouble() * 260.0;
  if ((cwFreqHz - hetFreqHz).abs() < 120.0) {
    cwFreqHz = hetFreqHz > 1000.0 ? hetFreqHz - 220.0 : hetFreqHz + 220.0;
  }
  final cwWpm = 18.0 + random.nextDouble() * 7.0;
  final voiceOffSign = random.nextBool() ? 1.0 : -1.0;
  final voiceOffsetHz = voiceOffSign * (130.0 + random.nextDouble() * 90.0);
  final adjOffsetHz = 3800.0 + random.nextDouble() * 600.0;

  final hasQrn = qrnPerSecond > 0;
  final qrnRate = hasQrn ? (qrnPerSecond * 1.6).clamp(1.2, 6.0) : 0.0;
  final qrnDb = hasQrn
      ? ((qrnPeakDb - 18.0) * 0.45).clamp(-6.0, 3.0)
      : ssbLayerOffDb;

  final hasHet = interference.contains(NoiseInterference.heterodyneWhistle);
  final hasRtty = interference.contains(NoiseInterference.digitalHash);
  final hasCoVoice = interference.contains(NoiseInterference.mainsHum);
  final hasAdj =
      interference.contains(NoiseInterference.adjacentChannelBabble) &&
      adjacentBabbleDb != null;

  final config = SsbSimConfig(
    sampleRate: sampleRate,
    noiseFloorRms: noiseBedReferenceRms,
    qrnDb: qrnDb,
    qrnRate: qrnRate,
    hetDb: hasHet ? -6.0 : ssbLayerOffDb,
    hetFreqHz: hetFreqHz,
    cwDb: ssbLayerOffDb,
    cwFreqHz: cwFreqHz,
    cwWpm: cwWpm,
    cwIntermittent: true,
    rttyDb: hasRtty ? -5.5 : ssbLayerOffDb,
    rttyIntermittent: true,
    voiceDb: hasCoVoice ? -4.5 : ssbLayerOffDb,
    voiceOffsetHz: voiceOffsetHz,
    voiceTurnPauses: true,
    adjDb: hasAdj ? 30.0 : ssbLayerOffDb,
    adjOffsetHz: adjOffsetHz,
    adjLeakDb: hasAdj ? (30.0 - adjacentBabbleDb).clamp(18.0, 48.0) : 30.0,
    adjLeakOffsetHz: 400.0,
    splatterDb: hasAdj
        ? (adjacentBabbleDb - 4.0).clamp(-14.0, -5.0)
        : ssbLayerOffDb,
    seed: seed,
  );

  return SsbBasebandSimulator(config).renderLoopPcm(duration);
}
