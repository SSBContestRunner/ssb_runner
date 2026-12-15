import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// The mouse/keyboard action buttons plus the pinned key-reference icon.
class QsoConsoleActionRow extends ConsumerWidget {
  const new({super.key, required this.onOperationEvent});

  final void Function(OperationEvent event) onOperationEvent;

  static const _gap = 8.0;

  /// Buttons keep a uniform, breathing-width cell; above this cap a wider
  /// console only adds whitespace instead of stretching each key.
  static const _maxButtonWidth = 280.0;

  /// Width kept free for the pinned keyboard-reference icon.
  static const _keyReferenceWidth = 32.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(functionKeysRevisionProvider);
    final settings = ref.read(appSettingsProvider);

    // Every action keeps its button even when the operator has unbound its
    // key: Spare only means "no key cap", so a mouse click still reaches
    // the action and the phase hints can point at a visible control.
    final keyByAction = <OperationAction, String>{
      for (final binding in functionKeysFromSettings(settings))
        if (!binding.isSpare) binding.action!: binding.key.label,
    };

    // The shortcut icon stays pinned to the right at every width.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => _ActionGrid(
              keyByAction: keyByAction,
              available: constraints.maxWidth - _gap - _keyReferenceWidth,
              onOperationEvent: onOperationEvent,
            ),
          ),
        ),
        const SizedBox(width: _gap),
        _KeyReferenceButton(
          onPressed: () => showKeyReferenceDialog(
            context,
            settings: settings,
            canCustomize: !ref.read(isContestRunningProvider),
          ),
        ),
      ],
    );
  }
}

/// The action buttons in at most two rows of one shared cell width.
class _ActionGrid extends StatelessWidget {
  const new({
    required this.keyByAction,
    required this.available,
    required this.onOperationEvent,
  });

  final Map<OperationAction, String> keyByAction;
  final double available;
  final void Function(OperationEvent event) onOperationEvent;

  @override
  Widget build(BuildContext context) {
    final rows = _balancedRows(OperationAction.values);
    final buttonWidth = _buttonWidth(available, rows);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: QsoConsoleActionRow._gap,
      children: [
        for (final row in rows)
          _ActionGridRow(
            row: row,
            buttonWidth: buttonWidth,
            keyByAction: keyByAction,
            onOperationEvent: onOperationEvent,
          ),
      ],
    );
  }
}

class _ActionGridRow extends StatelessWidget {
  const new({
    required this.row,
    required this.buttonWidth,
    required this.keyByAction,
    required this.onOperationEvent,
  });

  final List<OperationAction> row;
  final double buttonWidth;
  final Map<OperationAction, String> keyByAction;
  final void Function(OperationEvent event) onOperationEvent;

  @override
  Widget build(BuildContext context) => Row(
    spacing: QsoConsoleActionRow._gap,
    children: [
      for (final action in row)
        _ActionButton(
          width: buttonWidth,
          keyLabel: keyByAction[action],
          action: action,
          onPressed: () => onOperationEvent(operationEventFor(action)),
        ),
    ],
  );
}

/// The shortcut event a console button dispatches.
///
/// A click has to reach the run with the same event as the matching F-key, so
/// the table mirrors the function-key mapping in `key_event_handler.dart`.
/// Splits the nine actions into one or two rows. At most five actions share
/// a row, so nine actions become 5 + 4 instead of one long, hard-to-scan row on
/// a wide console; the counts differ by one, so the last row never holds a
/// single button while the rows above it are full.
List<List<OperationAction>> _balancedRows(List<OperationAction> actions) {
  if (actions.isEmpty) {
    return const [];
  }

  final rowCount = (actions.length + 4) ~/ 5;
  final perRow = actions.length ~/ rowCount;
  final extra = actions.length % rowCount;
  final rows = <List<OperationAction>>[];
  var index = 0;

  for (var row = 0; row < rowCount; row++) {
    final take = perRow + (row < extra ? 1 : 0);
    rows.add(actions.sublist(index, index + take));
    index += take;
  }

  return rows;
}

/// One shared cell width for every row, so the rows line up as a grid. The
/// width is the narrowest cell that still fits the fullest row, capped at
/// `QsoConsoleActionRow._maxButtonWidth`.
double _buttonWidth(double available, List<List<OperationAction>> rows) {
  var width = double.infinity;

  for (final row in rows) {
    width = math.min(
      width,
      (available - QsoConsoleActionRow._gap * (row.length - 1)) / row.length,
    );
  }

  return math.min(width, QsoConsoleActionRow._maxButtonWidth);
}

class _ActionButton extends StatelessWidget {
  const new({
    required this.width,
    required this.keyLabel,
    required this.action,
    required this.onPressed,
  });

  final double width;
  final String? keyLabel;
  final OperationAction action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final label = keyLabel;

    return Tooltip(
      message: action == OperationAction.wipe
          ? l10n.keyTipClearInput
          : label == null
          ? action.label
          : l10n.sendTooltip('$label ${action.label}'),
      child: SizedBox(
        width: width,
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onPressed,
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(12),
            hoverColor: Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.12),
              scheme.surfaceContainerHighest,
            ),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (label != null) ...[
                    _Kbd(label: label),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      action.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyReferenceButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: IconButton(
        tooltip: AppLocalizations.of(context).keyboardReference,
        padding: EdgeInsets.zero,
        iconSize: 18,
        onPressed: onPressed,
        icon: const Icon(Icons.keyboard_outlined),
      ),
    );
  }
}

class _Kbd extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      height: 20,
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
          fontSize: 10,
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
