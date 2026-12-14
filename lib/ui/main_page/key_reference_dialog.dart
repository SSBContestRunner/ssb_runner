import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/key_bindings_dialog.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

Future<void> showKeyReferenceDialog(
  BuildContext context, {
  required AppSettings settings,
  required bool canCustomize,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) =>
        KeyReferenceDialog(settings: settings, canCustomize: canCustomize),
  );
}

class KeyReferenceDialog extends StatelessWidget {
  const new({super.key, required this.settings, required this.canCustomize});

  final AppSettings settings;
  final bool canCustomize;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Semantics(
        label: l10n.keyTipsSemantics,
        child: AlertDialog(
          scrollable: true,
          title: Text(l10n.keyReferenceTitle),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildFunctionKeys(context, l10n),
                  const SizedBox(height: 20),
                  ..._buildShortcuts(context, l10n),
                  if (!canCustomize) ..._buildLockNote(context, l10n),
                ],
              ),
            ),
          ),
          actions: _buildActions(context, l10n),
        ),
      ),
    );
  }

  /// The F1–F12 bindings, refreshed whenever the operator rebinds one.
  Widget _buildFunctionKeys(BuildContext context, AppLocalizations l10n) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.keyReferenceFunctions,
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<int>(
            valueListenable: settings.functionKeysRevision,
            builder: (context, _, _) => Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final binding in functionKeysFromSettings(settings))
                  SizedBox(
                    width: 172,
                    child: _FunctionKeyItem(
                      keyLabel: binding.key.label,
                      actionLabel:
                          binding.action?.label ?? l10n.keyReferenceSpare,
                    ),
                  ),
              ],
            ),
          ),
        ],
      );

  List<Widget> _buildShortcuts(BuildContext context, AppLocalizations l10n) => [
    Text(
      l10n.keyReferenceShortcuts,
      style: Theme.of(context).textTheme.labelSmall,
    ),
    const SizedBox(height: 4),
    _ShortcutRow(description: l10n.keyTipNextInput, keys: const ['Tab']),
    _ShortcutRow(
      description: l10n.keyTipPreviousInput,
      keys: const ['Shift', 'Tab'],
    ),
    _ShortcutRow(
      description: l10n.keyTipToggleCallExchange,
      keys: const ['Space'],
    ),
    _ShortcutRow(description: l10n.keyTipSendCallExchange, keys: const [';']),
    _ShortcutRow(description: l10n.keyTipSubmit, keys: const ['Enter']),
    _ShortcutRow(description: l10n.keyTipStopSending, keys: const ['Esc']),
  ];

  List<Widget> _buildLockNote(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return [
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.functionKeysRunningLock,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildActions(BuildContext context, AppLocalizations l10n) => [
    if (canCustomize)
      TextButton.icon(
        onPressed: () => _openCustomize(context),
        icon: const Icon(Icons.keyboard_outlined, size: 18),
        label: Text(l10n.customizeFunctionKeys),
      ),
    FilledButton(
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.close),
    ),
  ];

  Future<void> _openCustomize(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => KeyBindingsDialog(settings: settings),
    );
  }
}

class _FunctionKeyItem extends StatelessWidget {
  const new({required this.keyLabel, required this.actionLabel});

  final String keyLabel;
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isSpare =
        actionLabel == AppLocalizations.of(context).keyReferenceSpare;

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          _Kbd(label: keyLabel, minWidth: 28),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              actionLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: isSpare
                    ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
                    : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const new({required this.description, required this.keys});

  final String description;
  final List<String> keys;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              description,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurface),
            ),
          ),
          const SizedBox(width: 12),
          for (final key in keys) ...[
            _Kbd(label: key),
            const SizedBox(width: 4),
          ],
        ],
      ),
    );
  }
}

class _Kbd extends StatelessWidget {
  const new({required this.label, this.minWidth = 20});

  final String label;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      constraints: BoxConstraints(minWidth: minWidth),
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        label,
        style: AppDataText.style(
          context,
          fontSize: 11,
          color: scheme.onSurfaceVariant,
          metrics: const AppDataTextMetrics(
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}
