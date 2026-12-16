import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart'
    show ContestSessionPhase;
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest/contest_core_providers.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/update/update.dart';

/// Runs the ready action: reveal opens the file, installs confirm first.
Future<void> handleUpdateReadyAction(
  BuildContext context,
  WidgetRef ref,
  UpdateReadyInfo ready,
) async {
  final controller = ref.read(updateControllerProvider.notifier);
  final l10n = AppLocalizations.of(context);
  if (ready.action == UpdateInstallAction.revealDmg ||
      ready.action == UpdateInstallAction.revealZip) {
    final ok = await controller.reveal();
    if (!context.mounted) {
      return;
    }
    _showNotice(
      context,
      ok
          ? (ready.action == UpdateInstallAction.revealDmg
                ? l10n.updateRevealDmgHint
                : l10n.updateRevealZipHint)
          : l10n.updateInstallFailed,
    );
    return;
  }
  await _confirmAndRunInstall(context, ref);
}

typedef _InstallAttempt = ({
  String snapshot,
  bool training,
  UpdateReadyInfo ready,
});

_InstallAttempt? _installAttempt(BuildContext context, WidgetRef ref) {
  if (!context.mounted) {
    return null;
  }
  final state = ref.read(updateControllerProvider);
  final candidate = state.offer.candidate;
  final ready = state.offer.ready;
  if (candidate == null || ready == null) {
    return null;
  }
  return (
    snapshot: candidate.manifestSha256,
    training: ref.read(sessionPhaseProvider) != ContestSessionPhase.idle,
    ready: ready,
  );
}

bool _targetUnchanged(WidgetRef ref, _InstallAttempt attempt) {
  final current = ref.read(updateControllerProvider);
  final stillTraining =
      ref.read(sessionPhaseProvider) != ContestSessionPhase.idle;
  return current.offer.candidate?.manifestSha256 == attempt.snapshot &&
      stillTraining == attempt.training;
}

enum _AttemptOutcome { aborted, retry, completed }

/// Confirms the install against the current target and training state.
///
/// Target changes or a session starting while the dialog is open require a
/// fresh confirmation; training sessions get the interruption warning copy.
Future<void> _confirmAndRunInstall(BuildContext context, WidgetRef ref) async {
  while (true) {
    final outcome = await _runInstallAttempt(context, ref);
    if (outcome == _AttemptOutcome.retry) {
      continue;
    }
    return;
  }
}

Future<_AttemptOutcome> _runInstallAttempt(
  BuildContext context,
  WidgetRef ref,
) async {
  final attempt = _installAttempt(context, ref);
  if (attempt == null) {
    return _AttemptOutcome.aborted;
  }
  final confirmed = await _showConfirmDialog(
    context,
    ref,
    training: attempt.training,
    ready: attempt.ready,
  );
  if (confirmed != true || !context.mounted) {
    return _AttemptOutcome.aborted;
  }
  if (!_targetUnchanged(ref, attempt)) {
    return _AttemptOutcome.retry;
  }
  final installed = await ref.read(updateControllerProvider.notifier).install();
  if (installed || !context.mounted) {
    return _AttemptOutcome.completed;
  }
  _showNotice(context, _failureMessage(context, training: attempt.training));
  return _AttemptOutcome.completed;
}

String _failureMessage(BuildContext context, {required bool training}) {
  final l10n = AppLocalizations.of(context);
  return training ? l10n.updateSaveFailed : l10n.updateInstallFailed;
}

typedef _ConfirmCopy = ({
  String title,
  String body,
  String confirm,
  String cancel,
});

_ConfirmCopy _confirmCopy(
  BuildContext context,
  WidgetRef ref, {
  required bool training,
  required UpdateReadyInfo ready,
}) {
  final l10n = AppLocalizations.of(context);
  final version =
      ref.read(updateControllerProvider).offer.candidate?.manifest.tag ?? '';
  final isInstaller = ready.action == UpdateInstallAction.openInstaller;
  final standard = isInstaller
      ? (
          title: l10n.updateOpenInstallerConfirmTitle,
          body: l10n.updateOpenInstallerConfirmBody,
          confirm: l10n.updateOpenInstaller,
        )
      : (
          title: l10n.updateInstallConfirmTitle(version),
          body: l10n.updateInstallConfirmBody,
          confirm: l10n.updateInstallAndRestart,
        );
  if (training) {
    return (
      title: l10n.updateInstallConfirmTrainingTitle,
      body: l10n.updateInstallConfirmTrainingBody,
      confirm: l10n.updateInstallConfirmTrainingAction,
      cancel: l10n.cancel,
    );
  }
  return (
    title: standard.title,
    body: standard.body,
    confirm: standard.confirm,
    cancel: l10n.updateInstallLater,
  );
}

Future<bool?> _showConfirmDialog(
  BuildContext context,
  WidgetRef ref, {
  required bool training,
  required UpdateReadyInfo ready,
}) {
  final copy = _confirmCopy(context, ref, training: training, ready: ready);
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(copy.title),
      content: Text(copy.body),
      actions: [
        TextButton(
          key: const Key('updateConfirmCancel'),
          autofocus: true,
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(copy.cancel),
        ),
        FilledButton(
          key: const Key('updateConfirmAction'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(copy.confirm),
        ),
      ],
    ),
  );
}

void _showNotice(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(message)));
}
