import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_environment.dart';
import 'package:ssb_runner/training/difficulty/difficulty_incoming.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/difficulty/difficulty_validation.dart';

/// Schema version of the stored difficulty configuration record.
const int difficultyConfigSchemaVersion = 1;

/// Schema version of the stored difficulty selection record.
const int difficultySelectionSchemaVersion = 1;

/// Encodes one config as the versioned JSON record used by settings, review
/// snapshots and armed sessions.
Map<String, Object> encodeDifficultyConfig(DifficultyConfig config) {
  final incoming = config.incoming;
  final environment = config.environment;
  final layout = config.pileup.layout;
  final separation = config.pileup.separation;
  return {
    'v': difficultyConfigSchemaVersion,
    'src': config.sourcePresetId,
    'speed': incoming.voice.speedPercent,
    'snr': incoming.noise.targetSnrDb,
    'hiss': incoming.noise.receiverHiss,
    'clip': incoming.noise.inSignalNoise,
    'comp': incoming.voice.compression.code,
    'qsb': _effectJson(incoming.signal.qsb),
    'off': _effectJson(incoming.signal.carrierOffset),
    'var': _effectJson(incoming.signal.signalVariation),
    'hints': incoming.stageHints,
    'qrn': _effectJson(environment.qrn),
    'beat': _effectJson(environment.qrm.beatWhistle),
    'cw': _effectJson(environment.qrm.cw),
    'rtty': _effectJson(environment.qrm.rtty),
    'speech': _effectJson(environment.qrm.offsetSpeech),
    'adj': _effectJson(environment.adjacent.station),
    'leak': _effectJson(environment.adjacent.leak),
    'spl': _effectJson(environment.adjacent.splatter),
    'stations': layout.stations,
    'overlap': layout.overlap.code,
    'letters': layout.letterGapMs,
    'floor': layout.weakestSnrDb,
    'vol': _effectJson(separation.volume),
    'spd': _effectJson(separation.speed),
    'tone': _effectJson(separation.timbre),
    'freq': _effectJson(separation.frequency),
  };
}

/// Decodes a config record; returns null for anything malformed, out of range
/// or written by a newer schema version.
DifficultyConfig? decodeDifficultyConfig(Object? raw) {
  if (raw is! Map<String, Object?>) return null;
  if (raw['v'] != difficultyConfigSchemaVersion) return null;
  final source = raw['src'];
  if (source is! String || !DifficultyPresetRegistry.isOfficialId(source)) {
    return null;
  }
  final incoming = _decodeIncoming(raw);
  final environment = _decodeEnvironment(raw);
  final pileup = _decodePileup(raw);
  if (incoming == null || environment == null || pileup == null) return null;
  final config = DifficultyConfig(
    sourcePresetId: source,
    incoming: incoming,
    environment: environment,
    pileup: pileup,
  );
  return isValidDifficultyConfig(config) ? config : null;
}

/// Encodes the whole persisted selection record (choice + basis + slot).
Map<String, Object> encodeDifficultySelection(DifficultySelection selection) {
  final slot = selection.slot;
  final basis = selection.basisId;
  return {
    'v': difficultySelectionSchemaVersion,
    'selection': selection.presetId,
    'basis': basis,
    'basisVersion': DifficultyPresetRegistry.versionForId(basis),
    if (slot != null) 'slot': encodeDifficultyConfig(slot),
  };
}

/// Decodes a selection record; returns null when the record is corrupt or
/// belongs to a version this build does not understand.
DifficultySelection? decodeDifficultySelection(Object? raw) {
  if (raw is! Map<String, Object?>) return null;
  final parts = _selectionParts(raw);
  if (parts == null) return null;
  if (parts.id == DifficultyPresetRegistry.customId) {
    return _customSelection(parts);
  }
  if (!DifficultyPresetRegistry.isOfficialId(parts.id) ||
      parts.id != parts.basis) {
    return null;
  }
  return DifficultySelection.preset(parts.id, parts.slot);
}

({String id, String basis, DifficultyConfig? slot})? _selectionParts(
  Map<String, Object?> raw,
) {
  if (raw['v'] != difficultySelectionSchemaVersion) return null;
  final id = raw['selection'];
  final basis = raw['basis'];
  if (id is! String ||
      basis is! String ||
      !DifficultyPresetRegistry.isOfficialId(basis)) {
    return null;
  }
  final version = raw['basisVersion'];
  if (version is! int || version != _versionOf(basis)) return null;
  final slotRaw = raw['slot'];
  final slot = slotRaw == null ? null : decodeDifficultyConfig(slotRaw);
  if (slotRaw != null && slot == null) return null;
  return (id: id, basis: basis, slot: slot);
}

DifficultySelection? _customSelection(
  ({String id, String basis, DifficultyConfig? slot}) parts,
) {
  final slot = parts.slot;
  if (slot == null || slot.sourcePresetId != parts.basis) return null;
  return DifficultySelection.custom(slot);
}

int _versionOf(String id) => DifficultyPresetRegistry.versionForId(id);

Map<String, Object> _effectJson(DifficultyEffect effect) => {
  'on': effect.enabled,
  'lvl': effect.tier.code,
};

DifficultyEffect? _effectFrom(Object? raw) {
  if (raw is! Map<String, Object?>) return null;
  final on = raw['on'];
  final tier = DifficultyTier.tryFromCode(raw['lvl']);
  if (on is! bool || tier == null) return null;
  return DifficultyEffect(enabled: on, tier: tier);
}

int? _intField(Map<String, Object?> raw, String key) {
  final value = raw[key];
  return value is int ? value : null;
}

bool? _boolField(Map<String, Object?> raw, String key) {
  final value = raw[key];
  return value is bool ? value : null;
}

bool _anyNull(List<Object?> values) => values.any((value) => value == null);

DifficultyIncoming? _decodeIncoming(Map<String, Object?> raw) {
  final speed = _intField(raw, 'speed');
  final snr = _intField(raw, 'snr');
  final hiss = _boolField(raw, 'hiss');
  final clip = _boolField(raw, 'clip');
  final hints = _boolField(raw, 'hints');
  final compression = DifficultyTier.tryFromCode(raw['comp']);
  final qsb = _effectFrom(raw['qsb']);
  final offset = _effectFrom(raw['off']);
  final variation = _effectFrom(raw['var']);
  final values = <Object?>[
    speed,
    snr,
    hiss,
    clip,
    hints,
    compression,
    qsb,
    offset,
    variation,
  ];
  if (_anyNull(values)) return null;
  return DifficultyIncoming(
    voice: DifficultyVoice(speedPercent: speed!, compression: compression!),
    noise: DifficultyNoise(
      targetSnrDb: snr!,
      receiverHiss: hiss!,
      inSignalNoise: clip!,
    ),
    signal: DifficultySignal(
      qsb: qsb!,
      carrierOffset: offset!,
      signalVariation: variation!,
    ),
    stageHints: hints!,
  );
}

DifficultyEnvironment? _decodeEnvironment(Map<String, Object?> raw) {
  final qrn = _effectFrom(raw['qrn']);
  final beat = _effectFrom(raw['beat']);
  final cw = _effectFrom(raw['cw']);
  final rtty = _effectFrom(raw['rtty']);
  final speech = _effectFrom(raw['speech']);
  final adj = _effectFrom(raw['adj']);
  final leak = _effectFrom(raw['leak']);
  final splatter = _effectFrom(raw['spl']);
  final values = <Object?>[qrn, beat, cw, rtty, speech, adj, leak, splatter];
  if (_anyNull(values)) return null;
  return DifficultyEnvironment(
    qrn: qrn!,
    qrm: DifficultyQrm(
      beatWhistle: beat!,
      cw: cw!,
      rtty: rtty!,
      offsetSpeech: speech!,
    ),
    adjacent: DifficultyAdjacent(
      station: adj!,
      leak: leak!,
      splatter: splatter!,
    ),
  );
}

DifficultyPileup? _decodePileup(Map<String, Object?> raw) {
  final stations = _intField(raw, 'stations');
  final letters = _intField(raw, 'letters');
  final floor = _intField(raw, 'floor');
  final overlap = PileupOverlap.tryFromCode(raw['overlap']);
  final vol = _effectFrom(raw['vol']);
  final spd = _effectFrom(raw['spd']);
  final tone = _effectFrom(raw['tone']);
  final freq = _effectFrom(raw['freq']);
  final values = <Object?>[stations, letters, floor, overlap, vol, spd];
  final effectValues = <Object?>[tone, freq];
  if (_anyNull([...values, ...effectValues])) return null;
  return DifficultyPileup(
    layout: DifficultyPileupLayout(
      stations: stations!,
      overlap: overlap!,
      letterGapMs: letters!,
      weakestSnrDb: floor!,
    ),
    separation: DifficultySeparation(
      volume: vol!,
      speed: spd!,
      timbre: tone!,
      frequency: freq!,
    ),
  );
}
