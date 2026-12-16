import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/ui/main_page/update_confirm_dialogs.dart';
import 'package:ssb_runner/update/update.dart';

/// Fixed-width update area to the left of the topbar trophy icon.
///
/// The slot always reserves the widest state width so the contest title and
/// trailing tool icons never move when the state changes.
class UpdateTopbarSlot extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!PlatformCapabilities.supportsInAppUpdate) {
      return const SizedBox.shrink();
    }
    final state = ref.watch(updateControllerProvider);
    final l10n = AppLocalizations.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    final width = 160.0 * scale;
    return SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.centerRight,
        child: _buildContent(context, ref, state, l10n),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    UpdateUiState state,
    AppLocalizations l10n,
  ) {
    final controller = ref.read(updateControllerProvider.notifier);
    return switch (state.phase) {
      UpdatePhase.available => _availableButton(
        context,
        controller,
        state,
        l10n,
      ),
      UpdatePhase.downloading => _downloadingRow(
        context,
        controller,
        state,
        l10n,
      ),
      UpdatePhase.verifying => _verifyingRow(state, l10n),
      UpdatePhase.downloadFailed => _failedRow(
        context,
        controller,
        state,
        l10n,
      ),
      UpdatePhase.ready => _readyButton(context, ref, state, l10n),
      _ => const SizedBox.shrink(),
    };
  }

  String _info(UpdateUiState state, AppLocalizations l10n) {
    final candidate = state.offer.candidate;
    final asset = state.offer.asset;
    if (candidate == null || asset == null) {
      return '';
    }
    final sizeMb = (asset.size / (1024 * 1024)).toStringAsFixed(1);
    return l10n.updateVersionInfo(candidate.manifest.tag, sizeMb);
  }

  Widget _availableButton(
    BuildContext context,
    UpdateController controller,
    UpdateUiState state,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final info = _info(state, l10n);
    return Tooltip(
      message: info,
      child: FilledButton.icon(
        key: const Key('updateActionButton'),
        onPressed: controller.startDownload,
        style: _buttonStyle(scheme),
        icon: const Icon(Icons.download_outlined, size: 18),
        label: Text(l10n.updateButton, maxLines: 1),
      ),
    );
  }

  ButtonStyle _buttonStyle(ColorScheme scheme) => FilledButton.styleFrom(
    backgroundColor: scheme.secondaryContainer,
    foregroundColor: scheme.onSecondaryContainer,
    minimumSize: const Size(0, 40),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
  );

  Widget _downloadingRow(
    BuildContext context,
    UpdateController controller,
    UpdateUiState state,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (state.transfer.progress * 100).round();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: const Key('updateCancelButton'),
          onPressed: controller.cancelDownload,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            foregroundColor: scheme.primary,
            visualDensity: VisualDensity.compact,
          ),
          child: Text(l10n.cancel),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${l10n.updateDownloading} $percent%',
                key: const Key('updateProgressText'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 3),
              LinearProgressIndicator(
                value: state.transfer.progress,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _verifyingRow(UpdateUiState state, AppLocalizations l10n) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.updateVerifying,
          key: const Key('updateVerifyingText'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 3),
        const LinearProgressIndicator(minHeight: 4),
      ],
    );
  }

  Widget _failedRow(
    BuildContext context,
    UpdateController controller,
    UpdateUiState state,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final integrity =
        state.transfer.failure == UpdateFailure.integrity ||
        state.transfer.failure == UpdateFailure.format;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            integrity ? l10n.updateVerifyFailed : l10n.updateDownloadFailed,
            key: const Key('updateErrorText'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: scheme.error,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        TextButton(
          key: const Key('updateRetryButton'),
          onPressed: controller.startDownload,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            visualDensity: VisualDensity.compact,
          ),
          child: Text(l10n.updateRetry),
        ),
      ],
    );
  }

  Widget _readyButton(
    BuildContext context,
    WidgetRef ref,
    UpdateUiState state,
    AppLocalizations l10n,
  ) {
    final ready = state.offer.ready;
    if (ready == null) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final label = _readyLabel(ready, l10n);
    return Tooltip(
      message: _info(state, l10n),
      child: FilledButton(
        key: const Key('updateReadyButton'),
        onPressed: () =>
            unawaited(handleUpdateReadyAction(context, ref, ready)),
        style: _buttonStyle(scheme),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  String _readyLabel(UpdateReadyInfo ready, AppLocalizations l10n) =>
      switch (ready.action) {
        UpdateInstallAction.installAndRestart => l10n.updateInstallAndRestart,
        UpdateInstallAction.openInstaller => l10n.updateOpenInstaller,
        UpdateInstallAction.revealDmg => l10n.updateRevealDmg,
        UpdateInstallAction.revealZip => l10n.updateRevealZip,
      };
}
