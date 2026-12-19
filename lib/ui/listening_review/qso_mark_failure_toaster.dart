import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/live_question_mark_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:toastification/toastification.dart';

/// Live mark star for the callsign field; never requests input focus.
class LiveQuestionMarkButton extends ConsumerWidget {
  const new({super.key, this.size = 20, this.hitSize = 32});

  final double size;
  final double hitSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final marked = ref.watch(currentQuestionMarkProvider);
    final enabled = ref.watch(canEditQuestionMarkProvider);
    final label = marked ? l10n.unmarkRecord : l10n.markRecord;
    return Semantics(
      button: true,
      enabled: enabled,
      toggled: marked,
      label: label,
      child: Tooltip(
        message: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () => ref.read(currentQuestionMarkProvider.notifier).toggle()
              : null,
          child: SizedBox(
            width: hitSize,
            height: hitSize,
            child: Center(
              child: Icon(
                marked ? Icons.star_rounded : Icons.star_border_rounded,
                size: size,
                color: marked
                    ? scheme.tertiary
                    : scheme.onSurfaceVariant.withValues(
                        alpha: enabled ? 0.8 : 0.35,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a toast when a mark write fails and has been rolled back.
class QsoMarkFailureToaster extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    ref.listen(qsoMarkFailuresProvider, (previous, next) {
      final failure = next.value;
      if (failure == null || failure.seq == previous?.value?.seq) {
        return;
      }
      toastification.show(
        title: Text(l10n.markSaveFailed),
        type: ToastificationType.warning,
        style: ToastificationStyle.fillColored,
        autoCloseDuration: const Duration(seconds: 3),
      );
    });
    return const SizedBox.shrink();
  }
}

/// Shows a toast when the asynchronous settlement save fails.
class SettlementFailureToaster extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    ref.listen(settlementFailureProvider, (previous, next) {
      if (next.hasValue &&
          next.value != null &&
          previous?.value != next.value) {
        toastification.show(
          title: Text(l10n.settlementFailed),
          type: ToastificationType.warning,
          style: ToastificationStyle.fillColored,
          autoCloseDuration: const Duration(seconds: 5),
        );
      }
    });
    return const SizedBox.shrink();
  }
}
