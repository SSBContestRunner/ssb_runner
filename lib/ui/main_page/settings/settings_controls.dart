import 'package:material_ui/material_ui.dart';

/// Everything one settings dropdown needs to render.
typedef SettingsMenuSpec<T> = ({
  String label,
  bool enabled,
  T value,
  List<DropdownMenuEntry<T>> entries,
  ValueChanged<T?> onSelected,
});

/// Dropdown menu with a semantics label, shared by every settings page.
Widget settingsMenu<T>({required SettingsMenuSpec<T> spec}) {
  return Semantics(
    label: spec.label,
    child: DropdownMenu<T>(
      enabled: spec.enabled,
      expandedInsets: EdgeInsets.zero,
      initialSelection: spec.value,
      label: Text(spec.label),
      dropdownMenuEntries: spec.entries,
      onSelected: spec.onSelected,
    ),
  );
}

/// Exposes the field anchors so a deep link can scroll to its target.
class SettingsFocusRegistry extends InheritedWidget {
  const new({super.key, required this.keyFor, required super.child});

  final GlobalKey Function(String focusKey) keyFor;

  @override
  bool updateShouldNotify(SettingsFocusRegistry oldWidget) => false;
}

/// Wraps a field so a deep link can scroll to and focus it.
class SettingsFieldAnchor extends StatelessWidget {
  const new({super.key, required this.focusKey, required this.child});

  final String focusKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final registry = context
        .dependOnInheritedWidgetOfExactType<SettingsFocusRegistry>();
    if (registry == null) return child;
    return KeyedSubtree(key: registry.keyFor(focusKey), child: child);
  }
}

/// Section heading inside a settings page.
class SettingsSectionTitle extends StatelessWidget {
  const new({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text, style: Theme.of(context).textTheme.titleSmall);
  }
}

/// Inline explanation box with an icon.
class SettingsPanelNote extends StatelessWidget {
  const new({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// Tappable settings row; a null [onTap] renders it disabled and dimmed.
class SettingsListRow extends StatelessWidget {
  const new({super.key, required this.content, this.onTap});

  /// Icon, title and subtitle shown by the row.
  final ({IconData icon, String title, String subtitle}) content;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;

    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    content.icon,
                    size: 20,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        content.title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        content.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
