import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/navigation/external_link.dart';
import 'package:ssb_runner/state/contest_providers.dart';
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

/// The three colours one channel pill is painted with.
typedef _ChannelColors = ({Color background, Color foreground, Color border});

/// Switches to [targetUri], asking for confirmation when a practice run is active.
Future<void> confirmAndSwitchChannel(
  BuildContext context, {
  required Uri targetUri,
}) async {
  final isRunning = _isContestRunning(context);
  if (isRunning) {
    final confirmed = await _confirmRunningSwitch(context);
    if (confirmed != true) {
      return;
    }
  }

  debugNavigateToUrl(targetUri);
}

Future<bool?> _confirmRunningSwitch(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showDialog<bool>(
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
}

bool _isContestRunning(BuildContext context) {
  return ProviderScope.containerOf(
    context,
    listen: false,
  ).read(isContestRunningProvider);
}

/// Compact channel pill rendered next to the app title on deployed web builds.
///
/// On nightly builds this highlights the non-stable channel in amber; on both
/// stable and nightly builds it opens a small menu with the GitHub commit link
/// and a one-click jump to the counterpart channel.
class ReleaseChannelBadge extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final switchUri = AppInfo.channelSwitchUri;
    final commitUri = AppInfo.commitUri;
    final isNightly = AppInfo.isNightly;

    if (!isNightly && switchUri == null) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final pill = _ChannelPill(
      label: _badgeLabel(l10n, isNightly: isNightly),
      colors: _badgeColors(context, isNightly: isNightly),
      showMenuArrow: switchUri != null || commitUri != null,
    );

    if (switchUri == null && commitUri == null) {
      return pill;
    }

    return PopupMenuButton<_ChannelMenuAction>(
      key: const Key('channelSwitchTrigger'),
      tooltip: switchUri == null
          ? null
          : _switchLabel(l10n, isNightly: isNightly),
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (action) => _onSelected(context, action),
      itemBuilder: (menuContext) =>
          _menuItems(menuContext, isNightly: isNightly),
      child: MouseRegion(cursor: SystemMouseCursors.click, child: pill),
    );
  }

  String _badgeLabel(AppLocalizations l10n, {required bool isNightly}) =>
      isNightly
      ? l10n.releaseChannelNightly.toUpperCase()
      : l10n.releaseChannelStable;

  String _switchLabel(AppLocalizations l10n, {required bool isNightly}) =>
      isNightly ? l10n.switchToStable : l10n.switchToNightly;

  /// Amber for the nightly channel, the neutral surface colours otherwise.
  _ChannelColors _badgeColors(BuildContext context, {required bool isNightly}) {
    final scheme = Theme.of(context).colorScheme;
    if (!isNightly) {
      return (
        background: scheme.surfaceContainerHighest,
        foreground: scheme.onSurfaceVariant,
        border: scheme.outlineVariant,
      );
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return (
      background: isDark ? const Color(0xFF4A3100) : const Color(0xFFFFF3CD),
      foreground: isDark ? const Color(0xFFFFD08A) : const Color(0xFF7A4F01),
      border: isDark ? const Color(0xFF8C5F00) : const Color(0xFFE0B454),
    );
  }

  void _onSelected(BuildContext context, _ChannelMenuAction action) {
    switch (action) {
      case _ChannelMenuAction.openCommit:
        final commitUri = AppInfo.commitUri;
        if (commitUri != null) {
          debugOpenExternalUrl(commitUri);
        }
      case _ChannelMenuAction.switchChannel:
        final switchUri = AppInfo.channelSwitchUri;
        if (switchUri != null) {
          unawaited(confirmAndSwitchChannel(context, targetUri: switchUri));
        }
    }
  }

  List<PopupMenuEntry<_ChannelMenuAction>> _menuItems(
    BuildContext menuContext, {
    required bool isNightly,
  }) {
    final l10n = AppLocalizations.of(menuContext);
    final shortCommit = AppInfo.gitCommitShort;
    final commitUri = AppInfo.commitUri;
    final switchUri = AppInfo.channelSwitchUri;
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
    if (switchUri == null) {
      return items;
    }
    if (items.isNotEmpty) {
      items.add(const PopupMenuDivider());
    }
    items.add(_switchMenuItem(menuContext, switchUri, isNightly: isNightly));
    return items;
  }

  PopupMenuItem<_ChannelMenuAction> _switchMenuItem(
    BuildContext menuContext,
    Uri switchUri, {
    required bool isNightly,
  }) {
    final l10n = AppLocalizations.of(menuContext);
    return PopupMenuItem<_ChannelMenuAction>(
      key: const Key('channelMenuSwitchItem'),
      value: _ChannelMenuAction.switchChannel,
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          isNightly ? Icons.verified_outlined : Icons.science_outlined,
          size: 18,
        ),
        title: Text(_switchLabel(l10n, isNightly: isNightly)),
        subtitle: Text(
          '${switchUri.host}\n${l10n.channelSwitchOriginNote}',
          style: Theme.of(menuContext).textTheme.bodySmall,
        ),
      ),
    );
  }
}

/// The pill itself: the channel name and an optional menu arrow.
class _ChannelPill extends StatelessWidget {
  const new({
    required this.label,
    required this.colors,
    required this.showMenuArrow,
  });

  final String label;
  final _ChannelColors colors;
  final bool showMenuArrow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: colors.border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppDataText.style(
              context,
              fontSize: 10,
              color: colors.foreground,
              metrics: const AppDataTextMetrics(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ),
          if (showMenuArrow) ...[
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 13, color: colors.foreground),
          ],
        ],
      ),
    );
  }
}

/// Version line shown under the app title in `AppTopbar`.
///
/// When a Git commit SHA was injected into the build (web CI builds), the short
/// SHA renders as a clickable link to the exact GitHub commit.
class AppVersionLabel extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shortCommit = AppInfo.gitCommitShort;
    final commitUri = AppInfo.commitUri;

    final baseStyle = AppDataText.style(
      context,
      fontSize: 12,
      color: scheme.onSurfaceVariant,
      metrics: const AppDataTextMetrics(letterSpacing: 0.4),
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
