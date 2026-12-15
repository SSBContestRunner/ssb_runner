import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

/// "End this session" is always available once a run exists, including while
/// paused. Ending always discards the remaining run, so both states ask first
/// through the same dialog; only the body copy differs.
class SessionEndButton extends ConsumerWidget {
  const new({super.key, required this.isPaused});

  final bool isPaused;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: double.infinity,
      height: 40,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: scheme.error,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0.1),
        ),
        onPressed: () => _confirmEnd(context, ref),
        icon: const Icon(Icons.close_rounded, size: 16),
        label: Text(l10n.endSession),
      ),
    );
  }

  Future<void> _confirmEnd(BuildContext context, WidgetRef ref) async {
    final manager = ref.read(contestManagerProvider);
    final count = ref.read(qsoRecordListProvider).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) =>
          _EndConfirmDialog(count: count, paused: isPaused),
    );
    if (confirmed == true) {
      manager.stopContest();
    }
  }
}

class _EndConfirmDialog extends StatelessWidget {
  const new({required this.count, required this.paused});

  final int count;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final body = paused ? l10n.endPausedBody(count) : l10n.endRunningBody;

    return AlertDialog(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      icon: Icon(Icons.warning_amber_rounded, color: scheme.error, size: 28),
      title: Text(l10n.endPausedTitle),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.endPausedConfirm),
        ),
      ],
    );
  }
}
