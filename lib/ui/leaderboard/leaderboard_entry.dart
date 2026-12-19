import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_page.dart';

/// Opens the online ranked leaderboard page from the main topbar.
class LeaderboardEntryButton extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      key: const Key('leaderboardEntryButton'),
      tooltip: l10n.leaderboardEntryTooltip,
      onPressed: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const LeaderboardPage())),
      icon: const Icon(Icons.leaderboard_outlined),
    );
  }
}
