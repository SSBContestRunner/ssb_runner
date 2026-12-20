/// Leaf value objects of the SSB channel simulator configuration tree.
///
/// Each leaf holds at most four fields and is a `const` value object, so a
/// caller only names the layer it wants to change and every other layer keeps
/// its production default. The flat `...Db` convention is preserved: every
/// level is in dB relative to the calibrated white-noise floor, and a value at
/// [ssbLayerOffDb] disables the layer.
library;

import 'package:ssb_runner/audio/ssb_sim_types.dart';

/// Session format of one simulator run.
class SsbSessionConfig {
  const new({
    this.sampleRate = 24000,
    this.blockSize = 256,
    this.sideband = SsbSideband.usb,
    this.seed = 0,
  });

  /// PCM sample rate of the rendered bed, in Hz.
  final int sampleRate;

  /// Samples generated per simulator block.
  final int blockSize;

  /// Which sideband the product detector selects.
  final SsbSideband sideband;

  /// Deterministic seed; every noise source derives its own stream from it.
  final int seed;
}

/// Audio passband and calibrated noise floor of the receiver.
class SsbPassbandConfig {
  const new({
    this.lowHz = 300.0,
    this.bandwidthHz = 2400.0,
    this.noiseFloorRms = 0.12,
    this.hissEnabled = true,
  });

  /// Lower edge of the IF passband, in Hz.
  final double lowHz;

  /// Requested passband width, in Hz (the effective width is never < 600 Hz).
  final double bandwidthHz;

  /// Post-IF RMS of the white-noise floor alone, in full-scale units.
  ///
  /// This calibration reference stays populated even when [hissEnabled] is
  /// false so QRN and QRM keep their level relative to the same floor.
  final double noiseFloorRms;

  /// Whether the calibrated white-noise floor is mixed into the bed PCM.
  final bool hissEnabled;
}

/// Poisson lognormal sferic (QRN) source.
class SsbSfericConfig {
  const new({this.db = 0.0, this.rate = 4.0, this.sigma = 1.45});

  /// Level relative to [SsbPassbandConfig.noiseFloorRms]; [ssbLayerOffDb] off.
  final double db;

  /// Mean arrivals per second.
  final double rate;

  /// Lognormal amplitude spread of one sferic.
  final double sigma;
}

/// Dual-pole decay of one sferic impulse.
class SsbSfericDecayConfig {
  const new({
    this.tauFast = 0.0022,
    this.tauSlow = 0.010,
    this.slowWeight = 0.35,
  });

  /// Fast decay pole time constant, in seconds.
  final double tauFast;

  /// Slow decay pole time constant, in seconds.
  final double tauSlow;

  /// Weight of the slow pole in the summed decay.
  final double slowWeight;
}

/// Morse CW QRM with 4 ms raised-exponential keying edges.
class SsbCwQrmConfig {
  const new({
    this.db = ssbLayerOffDb,
    this.freqHz = 700.0,
    this.wpm = 22.0,
    this.intermittent = true,
  });

  /// Level relative to the calibrated noise floor; [ssbLayerOffDb] off.
  final double db;

  /// Sidetone frequency, in Hz.
  final double freqHz;

  /// Keying speed, in words per minute.
  final double wpm;

  /// Whether the station drops in and out in bursts.
  final bool intermittent;
}

/// Crystal-stable heterodyne carrier beat.
class SsbHeterodyneConfig {
  const new({this.db = ssbLayerOffDb, this.freqHz = 850.0});

  /// Level relative to the calibrated noise floor; [ssbLayerOffDb] off.
  final double db;

  /// Beat frequency, in Hz.
  final double freqHz;
}

/// Intermittent 45.45 baud continuous-phase 2-FSK RTTY QRM.
class SsbRttyQrmConfig {
  const new({
    this.db = ssbLayerOffDb,
    this.markHz = 2125.0,
    this.spaceHz = 2295.0,
    this.intermittent = true,
  });

  /// Level relative to the calibrated noise floor; [ssbLayerOffDb] off.
  final double db;

  /// Mark tone, in Hz.
  final double markHz;

  /// Space tone, in Hz.
  final double spaceHz;

  /// Whether the station drops in and out in bursts.
  final bool intermittent;
}

/// Off-frequency synthetic formant voice QRM (deliberately unintelligible).
class SsbVoiceQrmConfig {
  const new({
    this.db = ssbLayerOffDb,
    this.offsetHz = 120.0,
    this.turnPauses = true,
  });

  /// Level relative to the calibrated noise floor; [ssbLayerOffDb] off.
  final double db;

  /// Carrier offset from the receiver centre, in Hz.
  final double offsetHz;

  /// Whether the speaker pauses between overs.
  final bool turnPauses;
}

/// Adjacent-channel SSB voice, stopband leak and envelope-gated splatter.
class SsbAdjacentQrmConfig {
  const new({
    this.db = ssbLayerOffDb,
    this.offsetHz = 4100.0,
    this.leakDb = 28.0,
    this.leakOffsetHz = 400.0,
  });

  /// Level relative to the calibrated noise floor; [ssbLayerOffDb] off.
  final double db;

  /// Carrier offset of the adjacent station, in Hz.
  final double offsetHz;

  /// Attenuation of the stopband skirt leak, in dB; null disables the leak.
  ///
  /// A disabled leak must drop its gain to zero instead of encoding a 0 dB
  /// attenuation, which would make the skirt as loud as the station itself.
  final double? leakDb;

  /// Offset at which the leaked copy appears, in Hz.
  final double leakOffsetHz;
}

/// Level guard applied to the rendered loop.
class SsbOutputGuardConfig {
  const new({
    this.splatterDb = ssbLayerOffDb,
    this.seamFadeMs = 200,
    this.peakCeiling = 0.891,
    this.enableAgc = false,
  });

  /// Broadband splatter level; [ssbLayerOffDb] off.
  final double splatterDb;

  /// Equal-power seam crossfade length, in milliseconds.
  final int seamFadeMs;

  /// Peak ceiling of the look-ahead limiter, in full-scale units.
  final double peakCeiling;

  /// Whether the optional output AGC runs.
  final bool enableAgc;
}
