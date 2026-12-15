import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Edits the F1–F12 bindings. Kept from the previous settings panel; saving
/// writes through [AppSettings] so the console and reference refresh together.
class KeyBindingsDialog extends StatefulWidget {
  const new({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<KeyBindingsDialog> createState() => _KeyBindingsDialogState();
}

class _KeyBindingsDialogState extends State<KeyBindingsDialog> {
  late final Map<FunctionKey, String> bindings;

  @override
  void initState() {
    super.initState();
    bindings = {
      for (final binding in widget.settings.functionKeyBindings)
        binding.key: binding.action?.id ?? _spareBindingValue,
    };
  }

  /// The editor draft in [FunctionKey.values] order, resolved through the same
  /// normalizer the loader uses so the inline hint and the save guard can
  /// never disagree.
  List<FunctionKeyBinding> get _draft => [
    for (final key in FunctionKey.values)
      FunctionKeyBinding(key, OperationAction.fromId(bindings[key])),
  ];

  List<FunctionKeyIssue> get _issues =>
      normalizeFunctionKeyBindings(_draft).issues;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final issues = _issues;

    return AlertDialog(
      scrollable: true,
      title: Text(l10n.functionKeysTitle),
      content: SizedBox(
        width: 360,
        child: Column(
          children: [
            if (issues.isNotEmpty) _buildIssues(context, l10n, issues),
            ..._buildKeyRows(context, l10n),
          ],
        ),
      ),
      actions: _buildActions(context, l10n),
    );
  }

  Widget _buildIssues(
    BuildContext context,
    AppLocalizations l10n,
    List<FunctionKeyIssue> issues,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final issue in issues)
            Text(
              l10n.functionKeysConflict(
                issue.action!.label,
                issue.winner!.label,
                issue.key.label,
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildKeyRows(BuildContext context, AppLocalizations l10n) => [
    for (final key in FunctionKey.values)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DropdownButtonFormField<String>(
          initialValue: bindings[key],
          isExpanded: true,
          decoration: InputDecoration(labelText: key.label),
          items: _optionsFor(context, key, l10n),
          onChanged: (id) => _selectBinding(key, id),
        ),
      ),
  ];

  /// Spare plus every action, disabled when another key already owns it.
  List<DropdownMenuItem<String>> _optionsFor(
    BuildContext context,
    FunctionKey key,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return [
      DropdownMenuItem(
        value: _spareBindingValue,
        child: Text(l10n.keyReferenceSpare),
      ),
      for (final action in OperationAction.values)
        _actionItem(key, action, l10n, scheme),
    ];
  }

  void _selectBinding(FunctionKey key, String? id) {
    if (id == null) return;
    setState(() => bindings[key] = id);
  }

  List<Widget> _buildActions(BuildContext context, AppLocalizations l10n) => [
    TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(l10n.cancel),
    ),
    FilledButton(onPressed: () => _save(context), child: Text(l10n.save)),
  ];

  Future<void> _save(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_issues.isNotEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.functionKeysUnique)));
      return;
    }
    final saved = await widget.settings.setFunctionKeyBindings(_draft);
    if (!context.mounted) return;
    if (!saved) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.functionKeysUnique)));
      return;
    }
    Navigator.pop(context);
  }

  /// A disabled option carries its owner in the item text, so tapping it does
  /// nothing visible only because the reason is already right there. The text
  /// is the semantic label too, which a hover-only tooltip could never be.
  DropdownMenuItem<String> _actionItem(
    FunctionKey key,
    OperationAction action,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final owner = _ownerOf(key, action);
    return DropdownMenuItem(
      value: action.id,
      enabled: owner == null,
      child: Text.rich(
        TextSpan(
          text: action.label,
          children: [
            if (owner != null)
              TextSpan(
                text: '  ${l10n.functionKeysUsedByKey(owner.label)}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// The key that currently owns [action] other than [key], so the editor can
  /// name the owner instead of just greying the option out.
  FunctionKey? _ownerOf(FunctionKey key, OperationAction action) {
    for (final entry in bindings.entries) {
      if (entry.key != key && entry.value == action.id) return entry.key;
    }
    return null;
  }
}

const _spareBindingValue = 'spare';
