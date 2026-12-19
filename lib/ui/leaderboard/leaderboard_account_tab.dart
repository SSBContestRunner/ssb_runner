import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_signed_out_view.dart';

/// Account security, privacy and deletion controls.
class LeaderboardAccountTab extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(leaderboardAccountControllerProvider);
    if (!account.isSignedIn) {
      return const LeaderboardSignedOutView();
    }
    if (account.pendingDeletion) {
      return const _PendingDeletionView();
    }
    return const _AccountView();
  }
}

class _PendingDeletionView extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final failure = ref.watch(
      leaderboardAccountControllerProvider.select((state) => state.failure),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (failure != null) ...[
          Text(
            leaderboardFailureMessage(l10n, failure),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          l10n.leaderboardPendingDeletion,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('leaderboardAccountCancelDeletionButton'),
          onPressed: () => unawaited(_cancelPendingDeletion(context, ref)),
          child: Text(l10n.leaderboardCancelDeletionAction),
        ),
      ],
    );
  }
}

Future<void> _cancelPendingDeletion(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final code = await promptLeaderboardRecoveryCode(
    context,
    title: l10n.leaderboardCancelDeletionAction,
  );
  if (code == null || code.isEmpty) {
    return;
  }
  await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .cancelDeletion(recoveryCode: code);
}

class _AccountView extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(leaderboardAccountControllerProvider);
    final me = account.me!;
    final failure = account.failure;
    final callsign = me.stationCallsign ?? l10n.leaderboardAnonymous;
    final continent = me.stationContinent ?? '-';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (failure != null) ...[
          Text(
            leaderboardFailureMessage(l10n, failure),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          l10n.leaderboardAccountTitle,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Text(l10n.leaderboardRecoveryPublicId(me.publicId)),
        const SizedBox(height: 4),
        Text(l10n.leaderboardAccountStation(callsign, continent)),
        const SizedBox(height: 4),
        Text(
          me.callsignVerified
              ? l10n.leaderboardVerifiedBadge
              : l10n.leaderboardUnverifiedBadge,
        ),
        const SizedBox(height: 4),
        Text(
          l10n.leaderboardConsentAccepted(me.consentVersion ?? kConsentVersion),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          key: const Key('leaderboardHideCallsignSwitch'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.leaderboardPrivacyHideCallsign),
          value: me.hideCallsign,
          onChanged: (value) =>
              unawaited(_updatePrivacy(context, ref, hideCallsign: value)),
        ),
        const SizedBox(height: 8),
        _buildActions(context, ref, l10n),
      ],
    );
  }

  Widget _buildActions(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          key: const Key('leaderboardRotateTokenButton'),
          onPressed: () => unawaited(_rotateToken(ref)),
          child: Text(l10n.leaderboardRotateTokenAction),
        ),
        OutlinedButton(
          key: const Key('leaderboardRotateRecoveryButton'),
          onPressed: () => unawaited(_rotateRecovery(context, ref)),
          child: Text(l10n.leaderboardRotateRecoveryAction),
        ),
        OutlinedButton(
          key: const Key('leaderboardChangeCallsignButton'),
          onPressed: () => unawaited(_changeCallsign(context, ref)),
          child: Text(l10n.leaderboardChangeCallsignAction),
        ),
        OutlinedButton(
          key: const Key('leaderboardSubmitClaimButton'),
          onPressed: () => unawaited(_submitClaim(context, ref)),
          child: Text(l10n.leaderboardSubmitClaimAction),
        ),
        OutlinedButton(
          key: const Key('leaderboardDeleteButton'),
          onPressed: () => unawaited(_deleteAccount(context, ref)),
          child: Text(l10n.leaderboardDeleteAction),
        ),
        OutlinedButton(
          key: const Key('leaderboardSignOutButton'),
          onPressed: () => unawaited(_signOut(context, ref)),
          child: Text(l10n.leaderboardSignOutAction),
        ),
      ],
    );
  }
}

Future<void> _rotateToken(WidgetRef ref) async {
  await ref.read(leaderboardAccountControllerProvider.notifier).rotateToken();
}

Future<void> _updatePrivacy(
  BuildContext context,
  WidgetRef ref, {
  required bool hideCallsign,
}) async {
  final l10n = AppLocalizations.of(context);
  final code = await promptLeaderboardRecoveryCode(
    context,
    title: l10n.leaderboardPrivacyAction,
  );
  if (code == null || code.isEmpty) {
    return;
  }
  await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .updatePrivacy(hideCallsign: hideCallsign, recoveryCode: code);
}

Future<void> _rotateRecovery(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final code = await promptLeaderboardRecoveryCode(
    context,
    title: l10n.leaderboardRotateRecoveryAction,
  );
  if (code == null || code.isEmpty) {
    return;
  }
  await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .rotateRecoveryCode(code);
}

Future<void> _changeCallsign(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final values = await promptLeaderboardForm(
    context,
    title: l10n.leaderboardChangeCallsignAction,
    firstLabel: l10n.leaderboardNewCallsignLabel,
    secondLabel: l10n.leaderboardRecoveryCodeLabel,
  );
  if (values == null) {
    return;
  }
  await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .changeCallsign(callsign: values.first, recoveryCode: values.second);
}

Future<void> _submitClaim(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final values = await promptLeaderboardForm(
    context,
    title: l10n.leaderboardSubmitClaimAction,
    firstLabel: l10n.leaderboardCallsignLabel,
    secondLabel: l10n.leaderboardEvidenceRefLabel,
  );
  if (values == null) {
    return;
  }
  final claim = await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .submitClaim(callsign: values.first, evidenceRef: values.second);
  if (claim != null) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.leaderboardClaimSubmitted)),
    );
  }
}

Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final code = await promptLeaderboardRecoveryCode(
    context,
    title: l10n.leaderboardDeleteDialogTitle,
    body: l10n.leaderboardDeleteDialogBody,
  );
  if (code == null || code.isEmpty) {
    return;
  }
  await ref.read(leaderboardAccountControllerProvider.notifier).deleteMe(code);
}

Future<void> _signOut(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final ok = await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .revokeToken();
  if (ok) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.leaderboardSignedOut)));
  }
}
