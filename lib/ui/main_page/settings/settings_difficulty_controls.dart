import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';

/// Edits one draft config, starting from the saved base when none exists.
typedef DifficultyConfigEdit = void Function(
  DifficultyConfig Function(DifficultyConfig) change,
);

/// Shared state of one editor row.
class DifficultyOptionContext {
  const new({
    required this.config,
    required this.base,
    required this.locked,
    required this.isDraft,
  });

  final DifficultyConfig config;
  final DifficultyConfig base;
  final bool locked;
  final bool isDraft;
}

/// Callbacks of the editor rows.
class DifficultyOptionActions {
  const new({required this.onEdit, this.onCount});

  final DifficultyConfigEdit onEdit;
  final ValueChanged<int>? onCount;
}

/// Which non-effect control a `DifficultyOptionRow` renders.
enum DifficultyOptionKind {
  speed,
  snr,
  floor,
  hiss,
  clip,
  hints,
  compression,
  letters,
}

/// Specification of one `DifficultyOptionRow`.
class DifficultyOptionSpec {
  const new({required this.kind, required this.context, required this.actions});

  final DifficultyOptionKind kind;
  final DifficultyOptionContext context;
  final DifficultyOptionActions actions;
}

/// Compact segmented control used by the profile editor and environment pick.
class DifficultySegmented<T> extends StatelessWidget {
  const new({
    super.key,
    required this.options,
    required this.selected,
    this.onChanged,
  });

  final List<({T value, String label})> options;
  final T selected;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [
        for (final option in options)
          ButtonSegment(value: option.value, label: Text(option.label)),
      ],
      selected: {selected},
      onSelectionChanged: onChanged == null
          ? null
          : (selection) => onChanged!(selection.first),
      style: SegmentedButton.styleFrom(
        backgroundColor: scheme.surfaceContainer,
        foregroundColor: scheme.onSurfaceVariant,
        selectedBackgroundColor: scheme.primaryContainer,
        selectedForegroundColor: scheme.onPrimaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        visualDensity: VisualDensity.compact,
        textStyle: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}

/// Marks a setting whose effective value differs from the saved base.
class DifficultyChangedFrame extends StatelessWidget {
  const new({super.key, required this.changed, required this.child});

  final bool changed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.only(left: changed ? 10 : 0),
    decoration: changed
        ? BoxDecoration(
            border: Border(
              left: BorderSide(
                color: Theme.of(context).colorScheme.primary,
                width: 3,
              ),
            ),
          )
        : null,
    child: child,
  );
}
