import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/update/update.dart';

typedef _UpdateSettingsPanel = ({
  BuildContext context,
  AppLocalizations l10n,
  UpdateUiState state,
  UpdateController controller,
  ColorScheme scheme,
});

/// Update channel selection, background checks and check results.
class SettingsUpdateSection extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final panel = (
      context: context,
      l10n: AppLocalizations.of(context),
      state: ref.watch(updateControllerProvider),
      controller: ref.read(updateControllerProvider.notifier),
      scheme: Theme.of(context).colorScheme,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _channelSection(panel),
        const SizedBox(height: 8),
        _autoCheckSwitch(panel),
        _checkRow(panel),
        if (panel.state.check.lastCheckAt > 0) _lastChecked(panel),
        if (_showsSkipButton(panel.state)) _skipButton(panel),
        _releasePageRow(panel),
      ],
    );
  }

  Widget _channelSection(_UpdateSettingsPanel panel) {
    final l10n = panel.l10n;
    final preview = panel.state.prefs.channel == UpdateChannel.preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionTitle(text: l10n.updateChannelSectionTitle),
        const SizedBox(height: 6),
        SegmentedButton<UpdateChannel>(
          key: const Key('updateChannelControl'),
          segments: [
            ButtonSegment(
              value: UpdateChannel.stable,
              label: Text(l10n.updateChannelStable),
            ),
            ButtonSegment(
              value: UpdateChannel.preview,
              label: Text(l10n.updateChannelPreview),
            ),
          ],
          selected: {panel.state.prefs.channel},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) {
              panel.controller.setChannel(selection.first);
            }
          },
        ),
        const SizedBox(height: 6),
        Text(
          preview
              ? l10n.updateChannelPreviewHint
              : l10n.updateChannelStableHint,
          key: const Key('updateChannelHint'),
          style: Theme.of(panel.context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SettingsPanelNote(
          icon: Icons.info_outline,
          text: l10n.updateChannelNote,
        ),
      ],
    );
  }

  Widget _autoCheckSwitch(_UpdateSettingsPanel panel) {
    final l10n = panel.l10n;
    return SwitchListTile(
      key: const Key('updateAutoCheckSwitch'),
      contentPadding: EdgeInsets.zero,
      title: Text(l10n.updateAutoCheck),
      subtitle: Text(l10n.updateAutoCheckSubtitle),
      value: panel.state.prefs.autoCheck,
      onChanged: (value) => panel.controller.setAutoCheck(value: value),
    );
  }

  Widget _checkRow(_UpdateSettingsPanel panel) {
    return SettingsListRow(
      key: const Key('updateCheckNowRow'),
      content: (
        icon: Icons.refresh,
        title: panel.l10n.updateCheckNow,
        subtitle: _statusText(panel.state, panel.l10n),
      ),
      onTap: panel.state.check.checking
          ? null
          : () => unawaited(panel.controller.check(manual: true)),
    );
  }

  Widget _lastChecked(_UpdateSettingsPanel panel) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, top: 4),
      child: Text(
        panel.l10n.updateLastChecked(
          _formatTime(panel.state.check.lastCheckAt),
        ),
        key: const Key('updateLastCheckedText'),
        style: Theme.of(panel.context).textTheme.bodySmall
            ?.copyWith(color: panel.scheme.onSurfaceVariant),
      ),
    );
  }

  bool _showsSkipButton(UpdateUiState state) =>
      state.offer.candidate != null &&
      state.offer.selectionStatus != UpdateSelectionStatus.skipped;

  Widget _skipButton(_UpdateSettingsPanel panel) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        key: const Key('updateSkipButton'),
        onPressed: panel.controller.skipCurrent,
        child: Text(panel.l10n.updateSkipVersion),
      ),
    );
  }

  Widget _releasePageRow(_UpdateSettingsPanel panel) {
    return SettingsListRow(
      key: const Key('updateReleasePageRow'),
      content: (
        icon: Icons.open_in_browser_outlined,
        title: panel.l10n.updateOpenReleasePage,
        subtitle: updateRepository,
      ),
      onTap: () => unawaited(panel.controller.openReleasePage()),
    );
  }

  String _statusText(UpdateUiState state, AppLocalizations l10n) {
    if (state.check.checking) {
      return l10n.updateChecking;
    }
    final failure = state.check.lastFailure;
    if (failure != null) {
      return _failureText(failure, l10n);
    }
    return _offerStatus(state, l10n);
  }

  String _offerStatus(UpdateUiState state, AppLocalizations l10n) {
    final status = state.offer.selectionStatus;
    if (status == UpdateSelectionStatus.noSignedRelease ||
        status == UpdateSelectionStatus.unsupported) {
      return l10n.updateVerificationUnavailable;
    }
    if (state.phase == UpdatePhase.skipped) {
      return l10n.updateSkippedVersion(state.prefs.skippedTag ?? '');
    }
    final candidate = state.offer.candidate;
    if (candidate != null) {
      return _offerText(state, candidate, l10n);
    }
    if (state.check.lastCheckAt > 0 || state.phase == UpdatePhase.upToDate) {
      return l10n.updateUpToDate;
    }
    return '';
  }

  String _failureText(UpdateFailure failure, AppLocalizations l10n) {
    return switch (failure) {
      UpdateFailure.signature ||
      UpdateFailure.integrity ||
      UpdateFailure.conflict ||
      UpdateFailure.format ||
      UpdateFailure.unsupported => l10n.updateVerificationUnavailable,
      UpdateFailure.offline ||
      UpdateFailure.timeout ||
      UpdateFailure.http ||
      UpdateFailure.disk ||
      UpdateFailure.cancelled ||
      UpdateFailure.install => l10n.updateCheckFailed,
    };
  }

  String _offerText(
    UpdateUiState state,
    UpdateCandidate candidate,
    AppLocalizations l10n,
  ) {
    final asset = state.offer.asset;
    if (asset == null) {
      return candidate.manifest.tag;
    }
    final sizeMb = (asset.size / (1024 * 1024)).toStringAsFixed(1);
    return l10n.updateVersionInfo(candidate.manifest.tag, sizeMb);
  }

  String _formatTime(int millis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    final minute = time.minute.toString().padLeft(2, '0');
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:$minute';
  }
}
