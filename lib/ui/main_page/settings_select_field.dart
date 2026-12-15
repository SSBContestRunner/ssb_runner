import 'package:material_ui/material_ui.dart';

/// Immutable option shown by a [SettingsSelectField].
@immutable
class SettingsSelectOption<T> {
  const new({required this.value, required this.label});

  final T value;
  final String label;
}

/// Everything a [SettingsSelectField] needs to render.
typedef SettingsSelectSpec<T> = ({
  String label,
  T value,
  List<SettingsSelectOption<T>> options,
  ValueChanged<T?> onSelected,
  bool enabled,
});

/// A select-only field whose displayed label always comes from the current
/// build.
///
/// `DropdownMenu` caches its text in an internal `TextEditingController` and
/// only rewrites it when `initialSelection` changes. Localizing a mounted
/// settings tab therefore leaves the label frozen until the user taps an
/// item. This widget has no controller: `SettingsSelectSpec` options are
/// rebuilt with the current `AppLocalizations`, so every mounted instance
/// repaints in the same frame.
class SettingsSelectField<T> extends StatelessWidget {
  const new({super.key, required this.spec});

  final SettingsSelectSpec<T> spec;

  /// Whether user interaction is enabled on this field.
  bool get enabled => spec.enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: spec.label,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: spec.label,
          enabled: spec.enabled,
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: spec.value,
            isExpanded: true,
            isDense: true,
            dropdownColor: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: spec.enabled
                  ? scheme.onSurface
                  : scheme.onSurface.withValues(alpha: 0.38),
            ),
            iconEnabledColor: scheme.onSurfaceVariant,
            iconDisabledColor: scheme.onSurface.withValues(alpha: 0.38),
            onChanged: spec.enabled ? spec.onSelected : null,
            items: spec.options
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
