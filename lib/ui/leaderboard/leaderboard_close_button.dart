import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

/// Closes a terminal run view and refreshes `/me` for the next lobby visit.
class LeaderboardResultCloseButton extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return TextButton(
      key: const Key('leaderboardResultCloseButton'),
      onPressed: () => _dismiss(ref),
      child: Text(l10n.leaderboardResultClose),
    );
  }
}

void _dismiss(WidgetRef ref) {
  ref.invalidate(rankedRunControllerProvider);
  unawaited(ref.read(leaderboardAccountControllerProvider.notifier).refresh());
}
