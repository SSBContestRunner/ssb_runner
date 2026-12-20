import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';

/// Reads and updates the optional effects on a [DifficultyConfig].

/// Current effect record of [id].
DifficultyEffect effectOf(DifficultyConfig config, DifficultyEffectId id) {
  if (_isIncomingEffect(id)) return _incomingEffect(config, id);
  if (_isQrmEffect(id)) return _qrmEffect(config, id);
  if (_isAdjacentEffect(id)) return _adjacentEffect(config, id);
  return _separationEffect(config, id);
}

/// Whether an effect actually sounds: the effect is on and, for adjacent
/// children, its parent station is on.
bool isEffectActive(DifficultyConfig config, DifficultyEffectId id) {
  if (id.isAdjacentChild && !config.environment.adjacent.station.enabled) {
    return false;
  }
  return effectOf(config, id).enabled;
}

/// Updates one effect's switch and/or remembered tier.
DifficultyConfig editEffect(
  DifficultyConfig config,
  DifficultyEffectId id, {
  bool? enabled,
  DifficultyTier? tier,
}) {
  final updated = effectOf(config, id);
  final next = DifficultyEffect(
    enabled: enabled ?? updated.enabled,
    tier: tier ?? updated.tier,
  );
  if (_isIncomingEffect(id)) return _replaceIncoming(config, id, next);
  if (_isQrmEffect(id)) return _replaceQrm(config, id, next);
  if (_isAdjacentEffect(id)) return _replaceAdjacent(config, id, next);
  return _replaceSeparation(config, id, next);
}

/// Turns off both base-noise sources and every interference source while
/// keeping speed, compression, pile-up layout, separation and hints.
DifficultyConfig clearInterference(DifficultyConfig config) {
  var next = editReceiverHiss(config, enabled: false);
  next = editInSignalNoise(next, enabled: false);
  for (final id in interferenceEffectIds) {
    next = editEffect(next, id, enabled: false);
  }
  return next;
}

/// Optional effects that are interference rather than caller separation.
///
/// Clearing interference turns these off. The pile-up separation switches
/// (volume, pace, tone, frequency) describe how the competitors differ from
/// the target station, so they survive the clear.
const List<DifficultyEffectId> interferenceEffectIds = [
  DifficultyEffectId.qsb,
  DifficultyEffectId.offset,
  DifficultyEffectId.variation,
  DifficultyEffectId.qrn,
  DifficultyEffectId.whistle,
  DifficultyEffectId.cw,
  DifficultyEffectId.rtty,
  DifficultyEffectId.speech,
  DifficultyEffectId.adjacent,
  DifficultyEffectId.leak,
  DifficultyEffectId.splatter,
];

/// Restores the immutable source preset while keeping the config's source id.
DifficultyConfig resetToSourcePreset(DifficultyConfig config) =>
    DifficultyPresetRegistry.configForId(config.sourcePresetId) ??
    DifficultyPresetRegistry.defaultConfig;

const Set<DifficultyEffectId> _incomingIds = {
  DifficultyEffectId.qsb,
  DifficultyEffectId.offset,
  DifficultyEffectId.variation,
};
const Set<DifficultyEffectId> _qrmIds = {
  DifficultyEffectId.qrn,
  DifficultyEffectId.whistle,
  DifficultyEffectId.cw,
  DifficultyEffectId.rtty,
  DifficultyEffectId.speech,
};
const Set<DifficultyEffectId> _adjacentIds = {
  DifficultyEffectId.adjacent,
  DifficultyEffectId.leak,
  DifficultyEffectId.splatter,
};

bool _isIncomingEffect(DifficultyEffectId id) => _incomingIds.contains(id);
bool _isQrmEffect(DifficultyEffectId id) => _qrmIds.contains(id);
bool _isAdjacentEffect(DifficultyEffectId id) => _adjacentIds.contains(id);

DifficultyEffect _incomingEffect(
  DifficultyConfig config,
  DifficultyEffectId id,
) => switch (id) {
  DifficultyEffectId.qsb => config.incoming.signal.qsb,
  DifficultyEffectId.offset => config.incoming.signal.carrierOffset,
  _ => config.incoming.signal.signalVariation,
};

DifficultyEffect _qrmEffect(DifficultyConfig config, DifficultyEffectId id) {
  final env = config.environment;
  return switch (id) {
    DifficultyEffectId.qrn => env.qrn,
    DifficultyEffectId.whistle => env.qrm.beatWhistle,
    DifficultyEffectId.cw => env.qrm.cw,
    DifficultyEffectId.rtty => env.qrm.rtty,
    _ => env.qrm.offsetSpeech,
  };
}

DifficultyEffect _adjacentEffect(
  DifficultyConfig config,
  DifficultyEffectId id,
) => switch (id) {
  DifficultyEffectId.adjacent => config.environment.adjacent.station,
  DifficultyEffectId.leak => config.environment.adjacent.leak,
  _ => config.environment.adjacent.splatter,
};

DifficultyEffect _separationEffect(
  DifficultyConfig config,
  DifficultyEffectId id,
) {
  final sep = config.pileup.separation;
  return switch (id) {
    DifficultyEffectId.volume => sep.volume,
    DifficultyEffectId.pace => sep.speed,
    DifficultyEffectId.tone => sep.timbre,
    _ => sep.frequency,
  };
}

DifficultyConfig _replaceIncoming(
  DifficultyConfig config,
  DifficultyEffectId id,
  DifficultyEffect next,
) {
  final signal = config.incoming.signal;
  final updated = switch (id) {
    DifficultyEffectId.qsb => signal.copyWith(qsb: next),
    DifficultyEffectId.offset => signal.copyWith(carrierOffset: next),
    _ => signal.copyWith(signalVariation: next),
  };
  return config.copyWith(incoming: config.incoming.copyWith(signal: updated));
}

DifficultyConfig _replaceQrm(
  DifficultyConfig config,
  DifficultyEffectId id,
  DifficultyEffect next,
) {
  final env = config.environment;
  final qrm = switch (id) {
    DifficultyEffectId.qrn => null,
    DifficultyEffectId.whistle => env.qrm.copyWith(beatWhistle: next),
    DifficultyEffectId.cw => env.qrm.copyWith(cw: next),
    DifficultyEffectId.rtty => env.qrm.copyWith(rtty: next),
    _ => env.qrm.copyWith(offsetSpeech: next),
  };
  return qrm == null
      ? config.copyWith(environment: env.copyWith(qrn: next))
      : config.copyWith(environment: env.copyWith(qrm: qrm));
}

DifficultyConfig _replaceAdjacent(
  DifficultyConfig config,
  DifficultyEffectId id,
  DifficultyEffect next,
) {
  final env = config.environment;
  final adj = switch (id) {
    DifficultyEffectId.adjacent => env.adjacent.copyWith(station: next),
    DifficultyEffectId.leak => env.adjacent.copyWith(leak: next),
    _ => env.adjacent.copyWith(splatter: next),
  };
  return config.copyWith(environment: env.copyWith(adjacent: adj));
}

DifficultyConfig _replaceSeparation(
  DifficultyConfig config,
  DifficultyEffectId id,
  DifficultyEffect next,
) {
  final sep = config.pileup.separation;
  final updated = switch (id) {
    DifficultyEffectId.volume => sep.copyWith(volume: next),
    DifficultyEffectId.pace => sep.copyWith(speed: next),
    DifficultyEffectId.tone => sep.copyWith(timbre: next),
    _ => sep.copyWith(frequency: next),
  };
  return config.copyWith(pileup: config.pileup.copyWith(separation: updated));
}
