import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/ui/main_page/qso_console_field_row.dart';
import 'package:toastification/toastification.dart';

/// Session-aware shell around the four console cells.
///
/// Owns the paused-session lock and the ignored-shortcut hint; the cells
/// themselves live in [QsoConsoleFieldRow].
class QsoConsoleInputArea extends ConsumerWidget {
  const new({super.key, required this.fieldHeight});

  final double fieldHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final phase = ref.watch(sessionPhaseProvider);
    _showIgnoredShortcutHint(ref, l10n);

    return QsoConsoleFieldRow(
      fieldHeight: fieldHeight,
      locked: _locksInput(phase),
      running: phase == ContestSessionPhase.running,
    );
  }

  static bool _locksInput(ContestSessionPhase phase) =>
      phase == ContestSessionPhase.paused ||
      phase == ContestSessionPhase.resuming;

  /// Explains a key press the current phase cannot use (today only `;`), so it
  /// never reads as a dead key or a broken input method.
  void _showIgnoredShortcutHint(WidgetRef ref, AppLocalizations l10n) {
    ref.listen(ignoredShortcutProvider, (previous, next) {
      if (next.seq == previous?.seq ||
          next.event != OperationEvent.hisCallAndMyExchange) {
        return;
      }
      toastification.show(
        title: Text(l10n.hintNothingToSend),
        type: ToastificationType.info,
        style: ToastificationStyle.fillColored,
        autoCloseDuration: const Duration(seconds: 2),
      );
    });
  }
}
