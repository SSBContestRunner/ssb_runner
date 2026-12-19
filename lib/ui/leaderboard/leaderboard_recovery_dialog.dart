import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

/// Shows the one-time recovery material over the page until confirmed.
///
/// The block is rendered as part of the widget tree rather than pushed on the
/// navigator so it can never be dismissed by tapping the barrier or pressing
/// back before the user explicitly confirms saving it.
class LeaderboardRecoveryDialog extends ConsumerWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(
      leaderboardAccountControllerProvider.select(
        (state) => state.recoveryInfo,
      ),
    );
    if (info == null) {
      return child;
    }
    final l10n = AppLocalizations.of(context);
    return Stack(
      children: [
        child,
        const ModalBarrier(dismissible: false, color: Colors.black54),
        Center(
          child: AlertDialog(
            title: Text(l10n.leaderboardRecoveryDialogTitle),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.leaderboardRecoveryDialogBody),
                  const SizedBox(height: 12),
                  Text(l10n.leaderboardRecoveryPlayerId(info.playerId ?? '-')),
                  Text(l10n.leaderboardRecoveryPublicId(info.publicId)),
                  Text(l10n.leaderboardRecoveryCodeValue(info.recoveryCode)),
                ],
              ),
            ),
            actions: [
              FilledButton(
                key: const Key('leaderboardRecoveryDialogConfirm'),
                onPressed: () => ref
                    .read(leaderboardAccountControllerProvider.notifier)
                    .acknowledgeRecoveryInfo(),
                child: Text(l10n.leaderboardRecoveryConfirm),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
