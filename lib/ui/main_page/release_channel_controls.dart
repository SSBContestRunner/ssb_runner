import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/navigation/external_link.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Test seam for verifying external links and channel navigation in widget tests.
@visibleForTesting
bool Function(Uri url) debugOpenExternalUrl = openExternalUrl;

/// Test seam for verifying same-tab channel navigation in widget tests.
@visibleForTesting
bool Function(Uri url) debugNavigateToUrl = navigateToUrl;

/// Opens a build/commit link in a new browser tab.
void openBuildCommitUrl(Uri url) => debugOpenExternalUrl(url);

enum _ChannelMenuAction { openCommit, switchChannel }

/// Switches to [targetUri], asking for confirmation when a practice run is active.
Future<void> confirmAndSwitchChannel(
  BuildContext context, {
  required Uri targetUri,
}) async {
  final isRunning = _isContestRunning(context);
  if (isRunning) {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.channelSwitchRunningTitle),
        content: Text(l10n.channelSwitchRunningBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.channelSwitchConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
  }

  debugNavigateToUrl(targetUri);
}

bool _isContestRunning(BuildContext context) {
  try {
    return context.read<ContestManager>().isContestRunning;
  } on ProviderNotFoundException {
    return false;
  }
}

/// Compact channel pill rendered next to the app title on deployed web builds.
///
/// On nightly builds this highlights the non-stable channel in amber; on both
/// stable and nightly builds it opens a small menu with the GitHub commit link
/// and a one-click jump to the counterpart channel.
class ReleaseChannelBadge extends StatelessWidget {
  const ReleaseChannelBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final switchUri = AppInfo.channelSwitchUri;
    final commitUri = AppInfo.commitUri;
    final isNightly = AppInfo.isNightly;

    if (!isNightly && switchUri == null) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bgColor;
    final Color fgColor;
    final Color borderColor;
    if (isNightly) {
      bgColor = isDark
          ? const Color(0xFF4A3100)
          : const Color(0xFFFFF3CD);
      fgColor = isDark
          ? const Color(0xFFFFD08A)
          : const Color(0xFF7A4F01);
      borderColor = isDark
          ? const Color(0xFF8C5F00)
          : const Color(0xFFE0B454);
    } else {
      bgColor = scheme.surfaceContainerHighest;
      fgColor = scheme.onSurfaceVariant;
      borderColor = scheme.outlineVariant;
    }

    final badgeLabel = isNightly
        ? l10n.releaseChannelNightly.toUpperCase()
        : l10n.releaseChannelStable;

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: borderColor, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            badgeLabel,
            style: AppDataText.style(
              context,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: fgColor,
              letterSpacing: 0.6,
            ),
          ),
          if (switchUri != null || commitUri != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 13, color: fgColor),
          ],
        ],
      ),
    );

    if (switchUri == null && commitUri == null) {
      return pill;
    }

    final switchLabel = isNightly
        ? l10n.switchToStable
        : l10n.switchToNightly;
    final shortCommit = AppInfo.gitCommitShort;

    return PopupMenuButton<_ChannelMenuAction>(
      key: const Key('channelSwitchTrigger'),
      tooltip: switchUri != null ? switchLabel : null,
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (action) {
        switch (action) {
          case _ChannelMenuAction.openCommit:
            if (commitUri != null) {
              debugOpenExternalUrl(commitUri);
            }
          case _ChannelMenuAction.switchChannel:
            if (switchUri != null) {
              confirmAndSwitchChannel(context, targetUri: switchUri);
            }
        }
      },
      itemBuilder: (menuContext) {
        final items = <PopupMenuEntry<_ChannelMenuAction>>[];
        if (commitUri != null && shortCommit != null) {
          items.add(
            PopupMenuItem<_ChannelMenuAction>(
              key: const Key('channelMenuCommitItem'),
              value: _ChannelMenuAction.openCommit,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.commit, size: 18),
                title: Text(l10n.openCommitOnGitHubTooltip(shortCommit)),
                subtitle: Text(
                  AppInfo.display,
                  style: AppDataText.style(menuContext, fontSize: 11),
                ),
              ),
            ),
          );
        }
        if (switchUri != null) {
          if (items.isNotEmpty) {
            items.add(const PopupMenuDivider());
          }
          items.add(
            PopupMenuItem<_ChannelMenuAction>(
              key: const Key('channelMenuSwitchItem'),
              value: _ChannelMenuAction.switchChannel,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  isNightly ? Icons.verified_outlined : Icons.science_outlined,
                  size: 18,
                ),
                title: Text(switchLabel),
                subtitle: Text(
                  '${switchUri.host}\n${l10n.channelSwitchOriginNote}',
                  style: Theme.of(menuContext).textTheme.bodySmall,
                ),
              ),
            ),
          );
        }
        return items;
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: pill,
      ),
    );
  }
}

/// Version line shown under the app title in [AppTopbar].
///
/// When a Git commit SHA was injected into the build (web CI builds), the short
/// SHA renders as a clickable link to the exact GitHub commit.
class AppVersionLabel extends StatelessWidget {
  const AppVersionLabel({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shortCommit = AppInfo.gitCommitShort;
    final commitUri = AppInfo.commitUri;

    final baseStyle = AppDataText.style(
      context,
      fontSize: 12,
      color: scheme.onSurfaceVariant,
      letterSpacing: 0.4,
    );

    if (shortCommit == null || commitUri == null) {
      return Text(
        AppInfo.display,
        key: const Key('appVersionLabel'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    final l10n = AppLocalizations.of(context);
    final versionPrefix = AppInfo.shortVersion;

    return Row(
      key: const Key('appVersionLabel'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$versionPrefix · ', style: baseStyle),
        Tooltip(
          message: l10n.openCommitOnGitHubTooltip(shortCommit),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: const Key('appCommitLink'),
              behavior: HitTestBehavior.opaque,
              onTap: () => debugOpenExternalUrl(commitUri),
              child: Text(
                shortCommit,
                style: baseStyle.copyWith(
                  color: scheme.primary,
                  decoration: TextDecoration.underline,
                  decorationColor: scheme.primary.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
