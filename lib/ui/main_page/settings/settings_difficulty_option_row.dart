import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_option_rows.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_strings.dart';

/// One simple editor row: sliders, switches, compression or read-only text.
class DifficultyOptionRow extends StatelessWidget {
  const new({super.key, required this.spec});

  final DifficultyOptionSpec spec;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final on = !spec.context.locked;
    final builders = <DifficultyOptionKind, Widget Function()>{
      DifficultyOptionKind.speed: () =>
          DifficultySliderRow(spec: _speedSpec(spec, l10n, on: on)),
      DifficultyOptionKind.snr: () =>
          DifficultySliderRow(spec: _snrSpec(spec, l10n, on: on)),
      DifficultyOptionKind.floor: () =>
          DifficultySliderRow(spec: _floorSpec(spec, l10n, on: on)),
      DifficultyOptionKind.hiss: () =>
          DifficultySwitchRow(spec: _hissSpec(spec, l10n, on: on)),
      DifficultyOptionKind.clip: () =>
          DifficultySwitchRow(spec: _clipSpec(spec, l10n, on: on)),
      DifficultyOptionKind.hints: () =>
          DifficultySwitchRow(spec: _hintsSpec(spec, l10n, on: on)),
      DifficultyOptionKind.compression: () =>
          DifficultyTierRow(spec: _compressionSpec(spec, l10n, on: on)),
      DifficultyOptionKind.letters: () =>
          DifficultyTextRow(spec: _lettersSpec(spec, l10n)),
    };
    return builders[spec.kind]!();
  }
}

DifficultySliderSpec _speedSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultySpeedLabel,
    valueText: difficultySpeedText(c.incoming.voice.speedPercent),
    minLabel: difficultySpeedText(DifficultyMapping.minSpeedPercent),
    maxLabel: difficultySpeedText(DifficultyMapping.maxSpeedPercent),
    value: c.incoming.voice.speedPercent,
    min: DifficultyMapping.minSpeedPercent,
    max: DifficultyMapping.maxSpeedPercent,
    changed:
        changed &&
        c.incoming.voice.speedPercent != b.incoming.voice.speedPercent,
    note: null,
    onChanged: on
        ? (v) => spec.actions.onEdit((cfg) => editSpeedPercent(cfg, v))
        : null,
  );
}

DifficultySliderSpec _snrSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  final hasBaseNoise = difficultyHasBaseNoise(c);
  return (
    label: l10n.difficultySnrLabel,
    valueText: difficultyDbText(c.incoming.noise.targetSnrDb),
    minLabel: difficultyDbText(DifficultyMapping.minSnrDb),
    maxLabel: difficultyDbText(DifficultyMapping.maxSnrDb),
    value: c.incoming.noise.targetSnrDb,
    min: DifficultyMapping.minSnrDb,
    max: DifficultyMapping.maxSnrDb,
    changed:
        changed && c.incoming.noise.targetSnrDb != b.incoming.noise.targetSnrDb,
    note: hasBaseNoise ? null : l10n.difficultyNoteReference,
    onChanged: on && hasBaseNoise
        ? (v) => spec.actions.onEdit((cfg) => editTargetSnrDb(cfg, v))
        : null,
  );
}

DifficultySliderSpec _floorSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyItemFloor,
    valueText: difficultyDbText(c.pileup.layout.weakestSnrDb),
    minLabel: difficultyDbText(DifficultyMapping.minWeakestSnrDb),
    maxLabel: difficultyDbText(DifficultyMapping.maxWeakestSnrDb),
    value: c.pileup.layout.weakestSnrDb,
    min: DifficultyMapping.minWeakestSnrDb,
    max: DifficultyMapping.maxWeakestSnrDb,
    changed:
        changed && c.pileup.layout.weakestSnrDb != b.pileup.layout.weakestSnrDb,
    note: null,
    onChanged: on
        ? (v) => spec.actions.onEdit((cfg) => editWeakestSnrDb(cfg, v))
        : null,
  );
}

DifficultySwitchSpec _hissSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyItemBed,
    value: c.incoming.noise.receiverHiss,
    changed:
        changed &&
        c.incoming.noise.receiverHiss != b.incoming.noise.receiverHiss,
    onChanged: on
        ? (v) => spec.actions.onEdit((cfg) => editReceiverHiss(cfg, enabled: v))
        : null,
  );
}

DifficultySwitchSpec _clipSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyItemClip,
    value: c.incoming.noise.inSignalNoise,
    changed:
        changed &&
        c.incoming.noise.inSignalNoise != b.incoming.noise.inSignalNoise,
    onChanged: on
        ? (v) =>
              spec.actions.onEdit((cfg) => editInSignalNoise(cfg, enabled: v))
        : null,
  );
}

DifficultySwitchSpec _hintsSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyHintsLabel,
    value: c.incoming.stageHints,
    changed: changed && c.incoming.stageHints != b.incoming.stageHints,
    onChanged: on
        ? (v) => spec.actions.onEdit((cfg) => editStageHints(cfg, enabled: v))
        : null,
  );
}

DifficultyTierSpec _compressionSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n, {
  required bool on,
}) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyItemCompression,
    value: c.incoming.voice.compression,
    changed:
        changed && c.incoming.voice.compression != b.incoming.voice.compression,
    onChanged: on
        ? (v) => spec.actions.onEdit((cfg) => editCompression(cfg, v))
        : null,
  );
}

DifficultyTextSpec _lettersSpec(
  DifficultyOptionSpec spec,
  AppLocalizations l10n,
) {
  final c = spec.context.config;
  final b = spec.context.base;
  final changed = spec.context.isDraft;
  return (
    label: l10n.difficultyItemLetters,
    value: '${c.pileup.layout.letterGapMs} ms',
    changed:
        changed && c.pileup.layout.letterGapMs != b.pileup.layout.letterGapMs,
  );
}
