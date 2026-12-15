import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_row.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_button.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

part 'qso_voice_replay_dialog_row.dart';

Future<void> showQsoVoiceReplayDialog(
  BuildContext context,
  List<QsoResult> corrections,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => QsoVoiceReplayDialog(items: corrections),
  );
}

class QsoVoiceReplayDialog extends ConsumerWidget {
  const new({super.key, required this.items});

  final List<QsoResult> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    final playback = ref.watch(qsoVoiceReplayProvider);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: height - 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(context, l10n, scheme),
            Divider(height: 1, color: scheme.outlineVariant),
            Flexible(
              child: items.isEmpty
                  ? const SizedBox(height: 64)
                  : ListView.builder(
                      itemExtent: 64,
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return _QsoVoiceReplayEntryRow(
                          item: item,
                          isPlaying: playback.playingId == item.id,
                        );
                      },
                    ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            _footer(context, l10n),
          ],
        ),
      ),
    );
  }

  Widget _header(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.correctionsDialogTitle(items.length),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.correctionsDialogSubtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            tooltip: l10n.close,
          ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }
}
