import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings/difficulty_draft.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_dialog.dart';
import 'package:toastification/toastification.dart';

/// Sticky bottom bar shown while a custom draft has unsaved changes.
class DifficultyDraftBar extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final draft = ref.watch(difficultyDraftProvider);
    if (draft == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.difficultyCustomDirty,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                l10n.difficultyApplyNext,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () =>
                    ref.read(difficultyDraftProvider.notifier).clear(),
                child: Text(l10n.cancel),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: () => _apply(context, ref, draft),
                child: Text(l10n.difficultyApply),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _apply(
    BuildContext context,
    WidgetRef ref,
    DifficultyConfig draft,
  ) async {
    final l10n = AppLocalizations.of(context);
    final selection = ref.read(settingsStateProvider).difficultySelection;
    final slot = selection.slot;
    if (slot != null && !selection.isCustom) {
      final name = l10n.difficultyCustomLabel(slot.sourcePresetId);
      final ok = await showDifficultyConfirm(
        context,
        title: l10n.difficultyOverwriteTitle,
        message: l10n.difficultyOverwriteHelp(name),
        accept: l10n.difficultyReplace,
      );
      if (!ok || !context.mounted) return;
    }
    final saved = await ref
        .read(settingsStateProvider.notifier)
        .saveDifficultySelection(DifficultySelection.custom(draft));
    if (!context.mounted) return;
    if (saved) {
      ref.read(difficultyDraftProvider.notifier).clear();
    }
    toastification.show(
      title: Text(saved ? l10n.difficultySavedToast : l10n.difficultySaveError),
      autoCloseDuration: const Duration(seconds: 2),
      type: saved ? ToastificationType.success : ToastificationType.warning,
      style: ToastificationStyle.fillColored,
    );
  }
}
