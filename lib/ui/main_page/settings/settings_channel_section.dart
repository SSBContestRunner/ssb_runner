import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';

/// Build info and release-channel switch rows, hidden for local builds.
class SettingsChannelSection extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final channelSwitchUri = AppInfo.channelSwitchUri;
    final hasCommit =
        AppInfo.commitUri != null && AppInfo.gitCommitShort != null;
    if (!hasCommit && channelSwitchUri == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Divider(color: scheme.outlineVariant),
        const SizedBox(height: 8),
        if (hasCommit) _CommitRow(l10n: l10n),
        if (channelSwitchUri != null)
          _ChannelRow(l10n: l10n, switchUri: channelSwitchUri),
      ],
    );
  }
}

class _CommitRow extends StatelessWidget {
  const new({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final commitUri = AppInfo.commitUri!;
    final channel = AppInfo.isNightly
        ? l10n.releaseChannelNightly
        : l10n.releaseChannelStable;

    return SettingsListRow(
      content: (
        icon: Icons.commit,
        title: l10n.buildInfoSectionTitle,
        subtitle: '${AppInfo.display} · ${AppInfo.gitCommitShort} · $channel',
      ),
      onTap: () => openBuildCommitUrl(commitUri),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const new({required this.l10n, required this.switchUri});

  final AppLocalizations l10n;
  final Uri switchUri;

  @override
  Widget build(BuildContext context) {
    return SettingsListRow(
      content: (
        icon: AppInfo.isNightly
            ? Icons.verified_outlined
            : Icons.science_outlined,
        title: AppInfo.isNightly ? l10n.switchToStable : l10n.switchToNightly,
        subtitle: '${switchUri.host} — ${l10n.channelSwitchOriginNote}',
      ),
      onTap: () => confirmAndSwitchChannel(context, targetUri: switchUri),
    );
  }
}
