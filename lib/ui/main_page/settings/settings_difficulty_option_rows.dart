import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_strings.dart';

typedef DifficultySliderSpec = ({
  String label,
  String valueText,
  String minLabel,
  String maxLabel,
  int value,
  int min,
  int max,
  bool changed,
  String? note,
  ValueChanged<int>? onChanged,
});

typedef DifficultySwitchSpec = ({
  String label,
  bool value,
  bool changed,
  ValueChanged<bool>? onChanged,
});

typedef DifficultyTierSpec = ({
  String label,
  DifficultyTier value,
  bool changed,
  ValueChanged<DifficultyTier>? onChanged,
});

typedef DifficultyTextSpec = ({String label, String value, bool changed});

/// Slider row of the difficulty editor.
class DifficultySliderRow extends StatelessWidget {
  const new({super.key, required this.spec});

  final DifficultySliderSpec spec;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall;
    return DifficultyChangedFrame(
      changed: spec.changed,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Text(spec.label), Text(spec.valueText)],
            ),
            Slider(
              value: spec.value.toDouble(),
              min: spec.min.toDouble(),
              max: spec.max.toDouble(),
              divisions: spec.max - spec.min,
              label: spec.valueText,
              onChanged: spec.onChanged == null
                  ? null
                  : (raw) => spec.onChanged!(raw.round()),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(spec.minLabel, style: muted),
                Text(spec.maxLabel, style: muted),
              ],
            ),
            if (spec.note case final note?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(note, style: muted),
              ),
          ],
        ),
      ),
    );
  }
}

/// Checkbox row of the difficulty editor.
class DifficultySwitchRow extends StatelessWidget {
  const new({super.key, required this.spec});

  final DifficultySwitchSpec spec;

  @override
  Widget build(BuildContext context) => DifficultyChangedFrame(
    changed: spec.changed,
    child: Material(
      type: MaterialType.transparency,
      child: CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(spec.label),
        value: spec.value,
        onChanged: spec.onChanged == null
            ? null
            : (v) => spec.onChanged!(v ?? false),
      ),
    ),
  );
}

/// Segmented tier row of the difficulty editor.
class DifficultyTierRow extends StatelessWidget {
  const new({super.key, required this.spec});

  final DifficultyTierSpec spec;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DifficultyChangedFrame(
      changed: spec.changed,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(spec.label),
          DifficultySegmented<DifficultyTier>(
            options: [
              for (final value in DifficultyTier.values)
                (value: value, label: difficultyTierLabel(l10n, value)),
            ],
            selected: spec.value,
            onChanged: spec.onChanged,
          ),
        ],
      ),
    );
  }
}

/// Read-only text row of the difficulty editor.
class DifficultyTextRow extends StatelessWidget {
  const new({super.key, required this.spec});

  final DifficultyTextSpec spec;

  @override
  Widget build(BuildContext context) => DifficultyChangedFrame(
    changed: spec.changed,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(spec.label), Text(spec.value)],
      ),
    ),
  );
}
