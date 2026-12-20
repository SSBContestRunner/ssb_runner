/// Configuration tree of the complex-baseband HF SSB channel simulator.
///
/// Direct architectural port of the reference Python simulator
/// (`debug/ssb_noise_sim/ssb_noise_sim.py`): all noise and interference
/// sources are synthesized in baseband and passed through one shared
/// 8th-order Elliptic IF bandpass filter (300–2700 Hz by default) plus a
/// product detector.
///
/// Level convention: every `db` field is in dB relative to the calibrated
/// white-noise floor of [SsbPassbandConfig.noiseFloorRms] (except
/// [SsbAdjacentQrmConfig.db], which is the pre-IF adjacent-channel level).
/// A level at [ssbLayerOffDb] disables the layer.
///
/// The tree groups 34 scalar knobs into four cohesive sub-configs so a call
/// site only names the layer it changes:
///
/// ```dart
/// const SsbSimConfig(qrm: SsbQrmConfig(cw: SsbCwQrmConfig(db: -5)));
/// ```
library;

import 'dart:math' as math;

import 'package:ssb_runner/audio/ssb_sim_layers.dart';
import 'package:ssb_runner/audio/ssb_sim_types.dart';

export 'package:ssb_runner/audio/ssb_sim_layers.dart';
export 'package:ssb_runner/audio/ssb_sim_types.dart';

/// Receiver format: sample rate, block size, sideband and the passband floor.
class SsbReceiverConfig {
  const new({
    this.session = const SsbSessionConfig(),
    this.passband = const SsbPassbandConfig(),
    this.randomStreamVersion = ssbCurrentRandomStreamVersion,
  });

  /// Sample rate, block size, sideband and seed.
  final SsbSessionConfig session;

  /// Passband edges and the calibrated noise floor.
  final SsbPassbandConfig passband;

  /// Random-stream layout: [ssbLegacyRandomStreamVersion] shares the white
  /// noise, splatter and voice-jitter sources, the current version derives one
  /// independent sub-stream per source.
  final int randomStreamVersion;
}

/// Atmospheric noise: sferic arrivals and their decay shape.
class SsbQrnConfig {
  const new({
    this.sferic = const SsbSfericConfig(),
    this.decay = const SsbSfericDecayConfig(),
  });

  /// Arrival rate, level and amplitude spread of the sferics.
  final SsbSfericConfig sferic;

  /// Dual-pole decay of one impulse.
  final SsbSfericDecayConfig decay;
}

/// Man-made interference inside the receiver passband.
class SsbQrmConfig {
  const new({
    this.cw = const SsbCwQrmConfig(),
    this.heterodyne = const SsbHeterodyneConfig(),
    this.rtty = const SsbRttyQrmConfig(),
    this.voice = const SsbVoiceQrmConfig(),
  });

  /// Morse CW bleed.
  final SsbCwQrmConfig cw;

  /// Carrier beat.
  final SsbHeterodyneConfig heterodyne;

  /// RTTY/FSK station.
  final SsbRttyQrmConfig rtty;

  /// Off-frequency formant voice.
  final SsbVoiceQrmConfig voice;
}

/// Adjacent-channel interference and the rendered-loop level guard.
class SsbOutputConfig {
  const new({
    this.adjacent = const SsbAdjacentQrmConfig(),
    this.guard = const SsbOutputGuardConfig(),
  });

  /// Adjacent-channel voice, skirt leak and splatter.
  final SsbAdjacentQrmConfig adjacent;

  /// Seam fade, peak ceiling and optional AGC.
  final SsbOutputGuardConfig guard;
}

/// Full configuration of the complex-baseband HF SSB channel simulator.
class SsbSimConfig {
  const new({
    this.receiver = const SsbReceiverConfig(),
    this.qrn = const SsbQrnConfig(),
    this.qrm = const SsbQrmConfig(),
    this.output = const SsbOutputConfig(),
  });

  /// Rebuilds the configuration from the flat map sent to the web worker.
  factory fromJson(Map<String, Object?> json) => SsbSimConfig(
    receiver: _receiverFrom(json),
    qrn: _qrnFrom(json),
    qrm: _qrmFrom(json),
    output: _outputFrom(json),
  );

  /// Receiver format, passband and noise floor.
  final SsbReceiverConfig receiver;

  /// Atmospheric noise.
  final SsbQrnConfig qrn;

  /// In-passband man-made interference.
  final SsbQrmConfig qrm;

  /// Adjacent-channel interference and the level guard.
  final SsbOutputConfig output;

  /// PCM sample rate of the rendered bed, in Hz.
  int get sampleRate => receiver.session.sampleRate;

  /// Upper edge of the IF passband that the sources are cut against, in Hz.
  double get highHz {
    final passband = receiver.passband;
    return passband.lowHz + math.max(600.0, passband.bandwidthHz);
  }

  /// Replaces the named sub-configs and keeps every other one untouched.
  SsbSimConfig copyWith({
    SsbReceiverConfig? receiver,
    SsbQrnConfig? qrn,
    SsbQrmConfig? qrm,
    SsbOutputConfig? output,
  }) => SsbSimConfig(
    receiver: receiver ?? this.receiver,
    qrn: qrn ?? this.qrn,
    qrm: qrm ?? this.qrm,
    output: output ?? this.output,
  );

  /// Serialised form used by the web noise-bed worker.
  Map<String, Object?> toJson() => <String, Object?>{
    'sampleRate': receiver.session.sampleRate,
    'blockSize': receiver.session.blockSize,
    'sideband': receiver.session.sideband.name,
    'lowHz': receiver.passband.lowHz,
    'bandwidthHz': receiver.passband.bandwidthHz,
    'noiseFloorRms': receiver.passband.noiseFloorRms,
    'hissEnabled': receiver.passband.hissEnabled,
    'randomStreamVersion': receiver.randomStreamVersion,
    'qrnDb': qrn.sferic.db,
    'qrnRate': qrn.sferic.rate,
    'qrnSigma': qrn.sferic.sigma,
    'qrnTauFast': qrn.decay.tauFast,
    'qrnTauSlow': qrn.decay.tauSlow,
    'qrnSlowWeight': qrn.decay.slowWeight,
    'cwDb': qrm.cw.db,
    'cwFreqHz': qrm.cw.freqHz,
    'cwWpm': qrm.cw.wpm,
    'cwIntermittent': qrm.cw.intermittent,
    'hetDb': qrm.heterodyne.db,
    'hetFreqHz': qrm.heterodyne.freqHz,
    'rttyDb': qrm.rtty.db,
    'rttyMarkHz': qrm.rtty.markHz,
    'rttySpaceHz': qrm.rtty.spaceHz,
    'rttyIntermittent': qrm.rtty.intermittent,
    'voiceDb': qrm.voice.db,
    'voiceOffsetHz': qrm.voice.offsetHz,
    'voiceTurnPauses': qrm.voice.turnPauses,
    'adjDb': output.adjacent.db,
    'adjOffsetHz': output.adjacent.offsetHz,
    'adjLeakDb': output.adjacent.leakDb,
    'adjLeakOffsetHz': output.adjacent.leakOffsetHz,
    'splatterDb': output.guard.splatterDb,
    'seed': receiver.session.seed,
    'seamFadeMs': output.guard.seamFadeMs,
    'peakCeiling': output.guard.peakCeiling,
    'enableAgc': output.guard.enableAgc,
  };
}

SsbReceiverConfig _receiverFrom(Map<String, Object?> json) => SsbReceiverConfig(
  session: SsbSessionConfig(
    sampleRate: _asInt(json, 'sampleRate'),
    blockSize: _asInt(json, 'blockSize'),
    sideband: _sidebandOf(json['sideband']),
    seed: _asInt(json, 'seed'),
  ),
  passband: SsbPassbandConfig(
    lowHz: _asDouble(json, 'lowHz'),
    bandwidthHz: _asDouble(json, 'bandwidthHz'),
    noiseFloorRms: _asDouble(json, 'noiseFloorRms'),
    // Payloads written before the hiss switch existed always mixed the hiss.
    hissEnabled:
        !json.containsKey('hissEnabled') || _asBool(json, 'hissEnabled'),
  ),
  // Payloads written before the stream split keep the legacy layout.
  randomStreamVersion: json.containsKey('randomStreamVersion')
      ? _asInt(json, 'randomStreamVersion')
      : ssbLegacyRandomStreamVersion,
);

SsbQrnConfig _qrnFrom(Map<String, Object?> json) => SsbQrnConfig(
  sferic: SsbSfericConfig(
    db: _asDouble(json, 'qrnDb'),
    rate: _asDouble(json, 'qrnRate'),
    sigma: _asDouble(json, 'qrnSigma'),
  ),
  decay: SsbSfericDecayConfig(
    tauFast: _asDouble(json, 'qrnTauFast'),
    tauSlow: _asDouble(json, 'qrnTauSlow'),
    slowWeight: _asDouble(json, 'qrnSlowWeight'),
  ),
);

SsbQrmConfig _qrmFrom(Map<String, Object?> json) => SsbQrmConfig(
  cw: SsbCwQrmConfig(
    db: _asDouble(json, 'cwDb'),
    freqHz: _asDouble(json, 'cwFreqHz'),
    wpm: _asDouble(json, 'cwWpm'),
    intermittent: _asBool(json, 'cwIntermittent'),
  ),
  heterodyne: SsbHeterodyneConfig(
    db: _asDouble(json, 'hetDb'),
    freqHz: _asDouble(json, 'hetFreqHz'),
  ),
  rtty: SsbRttyQrmConfig(
    db: _asDouble(json, 'rttyDb'),
    markHz: _asDouble(json, 'rttyMarkHz'),
    spaceHz: _asDouble(json, 'rttySpaceHz'),
    intermittent: _asBool(json, 'rttyIntermittent'),
  ),
  voice: SsbVoiceQrmConfig(
    db: _asDouble(json, 'voiceDb'),
    offsetHz: _asDouble(json, 'voiceOffsetHz'),
    turnPauses: _asBool(json, 'voiceTurnPauses'),
  ),
);

SsbOutputConfig _outputFrom(Map<String, Object?> json) => SsbOutputConfig(
  adjacent: SsbAdjacentQrmConfig(
    db: _asDouble(json, 'adjDb'),
    offsetHz: _asDouble(json, 'adjOffsetHz'),
    leakDb: _asNullableDouble(json, 'adjLeakDb'),
    leakOffsetHz: _asDouble(json, 'adjLeakOffsetHz'),
  ),
  guard: SsbOutputGuardConfig(
    splatterDb: _asDouble(json, 'splatterDb'),
    seamFadeMs: _asInt(json, 'seamFadeMs'),
    peakCeiling: _asDouble(json, 'peakCeiling'),
    enableAgc: _asBool(json, 'enableAgc'),
  ),
);

double _asDouble(Map<String, Object?> json, String key) =>
    (json[key]! as num).toDouble();

double? _asNullableDouble(Map<String, Object?> json, String key) =>
    (json[key] as num?)?.toDouble();

int _asInt(Map<String, Object?> json, String key) =>
    (json[key]! as num).toInt();

bool _asBool(Map<String, Object?> json, String key) => json[key]! as bool;

SsbSideband _sidebandOf(Object? name) => SsbSideband.values.firstWhere(
  (value) => value.name == name,
  orElse: () => SsbSideband.usb,
);
