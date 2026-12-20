import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_strings.dart';

/// Identity and label of one toggleable effect row.
class DifficultyEffectOption {
  const new({required this.id, required this.label, this.child = false});

  final DifficultyEffectId id;
  final String label;
  final bool child;
}

/// Checkbox plus tier segments for one effect or separation axis.
class DifficultyEffectOptionRow extends StatelessWidget {
  const new({
    super.key,
    required this.option,
    required this.context,
    required this.actions,
  });

  final DifficultyEffectOption option;
  final DifficultyOptionContext context;
  final DifficultyOptionActions actions;

  @override
  Widget build(BuildContext context) {
    final ctx = this.context;
    final config = ctx.config;
    final l10n = AppLocalizations.of(context);
    final effect = effectOf(config, option.id);
    final parentOff =
        option.id.isAdjacentChild &&
        !config.environment.adjacent.station.enabled;
    final inactive = ctx.locked || parentOff;
    final changed = ctx.isDraft && _effective(config) != _effective(ctx.base);
    final onToggle = _toggle(inactive: inactive);
    final onTier = _tier(disabled: inactive || !effect.enabled);
    final row = (
      label: option.label,
      child: option.child,
      enabled: effect.enabled,
      tier: effect.tier,
      changed: changed,
      onToggle: onToggle,
      onTier: onTier,
    );
    return _EffectRowLayout(spec: row, l10n: l10n);
  }

  ValueChanged<bool>? _toggle({required bool inactive}) => inactive
      ? null
      : (value) =>
            actions.onEdit((cfg) => editEffect(cfg, option.id, enabled: value));

  ValueChanged<DifficultyTier>? _tier({required bool disabled}) => disabled
      ? null
      : (value) =>
            actions.onEdit((cfg) => editEffect(cfg, option.id, tier: value));

  int _effective(DifficultyConfig config) => isEffectActive(config, option.id)
      ? effectOf(config, option.id).tier.code
      : 0;
}

typedef _EffectSpec = ({
  String label,
  bool child,
  bool enabled,
  DifficultyTier tier,
  bool changed,
  ValueChanged<bool>? onToggle,
  ValueChanged<DifficultyTier>? onTier,
});

class _EffectRowLayout extends StatelessWidget {
  const new({required this.spec, required this.l10n});

  final _EffectSpec spec;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) => DifficultyChangedFrame(
    changed: spec.changed,
    child: Padding(
      padding: EdgeInsets.only(left: spec.child ? 20 : 0, top: 2, bottom: 2),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: spec.enabled,
                onChanged: spec.onToggle == null
                    ? null
                    : (v) => spec.onToggle!(v ?? false),
              ),
              Flexible(child: Text(spec.label)),
            ],
          ),
          DifficultySegmented<DifficultyTier>(
            options: [
              for (final tier in DifficultyTier.values)
                (value: tier, label: difficultyTierLabel(l10n, tier)),
            ],
            selected: spec.tier,
            onChanged: spec.onTier,
          ),
        ],
      ),
    ),
  );
}

/// Pile-up controls that change the layout (station count / overlap).
enum DifficultyPileupControl { stations, overlap }

/// Station-count and overlap rows of the pile-up editor.
class DifficultyPileupOptionRow extends StatelessWidget {
  const new({
    super.key,
    required this.kind,
    required this.context,
    required this.actions,
  });

  final DifficultyPileupControl kind;
  final DifficultyOptionContext context;
  final DifficultyOptionActions actions;

  @override
  Widget build(BuildContext buildContext) {
    final l10n = AppLocalizations.of(buildContext);
    final c = context.config;
    final b = context.base;
    final locked = context.locked;
    return switch (kind) {
      DifficultyPileupControl.stations => _SegmentedLine(
        label: l10n.difficultyItemStations,
        changed:
            context.isDraft &&
            c.pileup.layout.stations != b.pileup.layout.stations,
        control: DifficultySegmented<int>(
          options: [
            for (
              var v = DifficultyMapping.minStations;
              v <= DifficultyMapping.maxStations;
              v++
            )
              (value: v, label: '$v'),
          ],
          selected: c.pileup.layout.stations,
          onChanged: locked ? null : actions.onCount,
        ),
      ),
      DifficultyPileupControl.overlap => _OverlapRow((
        config: c,
        base: b,
        locked: locked,
        isDraft: context.isDraft,
        onEdit: actions.onEdit,
      )),
    };
  }
}

class _SegmentedLine extends StatelessWidget {
  const new({
    required this.label,
    required this.changed,
    required this.control,
  });

  final String label;
  final bool changed;
  final Widget control;

  @override
  Widget build(BuildContext context) => DifficultyChangedFrame(
    changed: changed,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [Text(label), control],
    ),
  );
}

typedef _OverlapSpec = ({
  DifficultyConfig config,
  DifficultyConfig base,
  bool locked,
  bool isDraft,
  DifficultyConfigEdit onEdit,
});

class _OverlapRow extends StatelessWidget {
  const new(this.spec);

  final _OverlapSpec spec;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final overlap = spec.config.pileup.layout.overlap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SegmentedLine(
          label: l10n.difficultyItemOverlap,
          changed: spec.isDraft && overlap != spec.base.pileup.layout.overlap,
          control: DifficultySegmented<PileupOverlap>(
            options: [
              for (final value in PileupOverlap.values)
                (value: value, label: difficultyOverlapLabel(l10n, value)),
            ],
            selected: overlap,
            onChanged: spec.locked
                ? null
                : (value) => spec.onEdit((cfg) => editOverlap(cfg, value)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            '${l10n.difficultyGapMs} · '
            '${overlap.minGapMs}–${overlap.maxGapMs} ms',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
