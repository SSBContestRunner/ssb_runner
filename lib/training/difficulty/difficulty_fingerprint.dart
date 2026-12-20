import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_environment.dart';
import 'package:ssb_runner/training/difficulty/difficulty_incoming.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';
import 'package:ssb_runner/training/difficulty/difficulty_versions.dart';

const String _pileupModeId = 'pileup';

/// SHA-256 of the effective training inputs and behavior versions.
///
/// It covers the mode, effective question/signal/interference/pile-up/hint
/// values and every behavior version, while ignoring the source preset name
/// and the remembered tiers of disabled effects.
String trainingFingerprintFor(
  DifficultyConfig config,
  String modeId, {
  required int randomStreams,
}) {
  final lines = <String>[
    'mode=$modeId',
    'schema=${DifficultyVersions.schema}',
    'mapping=${DifficultyMapping.version}',
    'dsp=${DifficultyVersions.dsp}',
    'random=$randomStreams',
    ..._incomingLines(config.incoming),
    ..._environmentLines(config.environment),
    if (modeId == _pileupModeId) ..._pileupLines(config.pileup),
  ];
  return _digest(lines);
}

/// SHA-256 of only the inputs that shape the rendered bed PCM.
String bedFingerprintFor(
  DifficultyConfig config, {
  required int randomStreams,
}) {
  final env = config.environment;
  final lines = <String>[
    'bed=${DifficultyVersions.bedAlgorithm}',
    'dsp=${DifficultyVersions.dsp}',
    'random=$randomStreams',
    'hiss=${_boolTag(value: config.incoming.noise.receiverHiss)}',
    'qrn=${_tierTag(env.qrn)}',
    'beat=${_tierTag(env.qrm.beatWhistle)}',
    'cw=${_tierTag(env.qrm.cw)}',
    'rtty=${_tierTag(env.qrm.rtty)}',
    'speech=${_tierTag(env.qrm.offsetSpeech)}',
    'adj=${_adjacentTag(env.adjacent)}',
  ];
  return _digest(lines);
}

List<String> _incomingLines(DifficultyIncoming incoming) => [
  'speed=${incoming.voice.speedPercent}',
  'snr=${incoming.noise.targetSnrDb}',
  'hiss=${_boolTag(value: incoming.noise.receiverHiss)}',
  'clip=${_boolTag(value: incoming.noise.inSignalNoise)}',
  'comp=${incoming.voice.compression.code}',
  'qsb=${_tierTag(incoming.signal.qsb)}',
  'off=${_tierTag(incoming.signal.carrierOffset)}',
  'var=${_tierTag(incoming.signal.signalVariation)}',
  'hints=${_boolTag(value: incoming.stageHints)}',
];

List<String> _environmentLines(DifficultyEnvironment env) => [
  'qrn=${_tierTag(env.qrn)}',
  'beat=${_tierTag(env.qrm.beatWhistle)}',
  'cw=${_tierTag(env.qrm.cw)}',
  'rtty=${_tierTag(env.qrm.rtty)}',
  'speech=${_tierTag(env.qrm.offsetSpeech)}',
  'adj=${_adjacentTag(env.adjacent)}',
];

List<String> _pileupLines(DifficultyPileup pileup) {
  final layout = pileup.layout;
  final separation = pileup.separation;
  return [
    'stations=${layout.stations}',
    'overlap=${layout.overlap.code}',
    'letters=${layout.letterGapMs}',
    'floor=${layout.weakestSnrDb}',
    'timing=${DifficultyVersions.timingAlgorithm}',
    'vol=${_tierTag(separation.volume)}',
    'spd=${_tierTag(separation.speed)}',
    'tone=${_tierTag(separation.timbre)}',
    'freq=${_tierTag(separation.frequency)}',
  ];
}

/// Disabled effects hash as `0`, ignoring their remembered tier.
String _tierTag(DifficultyEffect effect) =>
    effect.enabled ? '${effect.tier.code}' : '0';

String _adjacentTag(DifficultyAdjacent adjacent) {
  if (!adjacent.station.enabled) return '0';
  return '${adjacent.station.tier.code}:${_tierTag(adjacent.leak)}:'
      '${_tierTag(adjacent.splatter)}';
}

String _boolTag({required bool value}) => value ? '1' : '0';

String _digest(List<String> lines) =>
    sha256.convert(utf8.encode(lines.join('\n'))).toString();
