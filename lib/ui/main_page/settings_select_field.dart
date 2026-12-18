import 'package:material_ui/material_ui.dart';

/// Immutable option shown by a [SettingsSelectField].
@immutable
class SettingsSelectOption<T> {
  const new({required this.value, required this.label});

  final T value;
  final String label;
}

/// A select-only field whose displayed label always comes from the current
/// build.
///
/// `DropdownMenu` caches its text in an internal `TextEditingController` and
/// only rewrites it when `initialSelection` changes. Localizing a mounted
/// settings tab therefore leaves the label frozen until the user taps an
/// item. This widget has no controller: [options] are rebuilt with the
/// current `AppLocalizations`, so every mounted instance repaints in the same
/// frame.
class SettingsSelectField<T> extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
    this.enabled = true,
  });

  final String label;
  final T value;
  final List<SettingsSelectOption<T>> options;
  final ValueChanged<T?> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, enabled: enabled),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            dropdownColor: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: enabled
                  ? scheme.onSurface
                  : scheme.onSurface.withValues(alpha: 0.38),
            ),
            iconEnabledColor: scheme.onSurfaceVariant,
            iconDisabledColor: scheme.onSurface.withValues(alpha: 0.38),
            onChanged: enabled ? onSelected : null,
            items: options
                .map(
                  (option) => DropdownMenuItem<T>(
                    value: option.value,
                    child: Text(option.label, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );
  }
}
