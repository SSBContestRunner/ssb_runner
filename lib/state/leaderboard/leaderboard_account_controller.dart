import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_pow.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store.dart'
    show LeaderboardCredentialStoreUnavailable;
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_account_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_transport_providers.dart';

part 'leaderboard_account_controller_credentials.dart';
part 'leaderboard_account_controller_privacy.dart';
part 'leaderboard_account_controller_session.dart';

/// Account and session controller of the leaderboard state layer.
final leaderboardAccountControllerProvider =
    NotifierProvider<LeaderboardAccountController, LeaderboardAccountState>(
      LeaderboardAccountController.new,
    );

class LeaderboardAccountController extends Notifier<LeaderboardAccountState> {
  /// Last `playerId` learned from an auth response in this process.
  String? knownPlayerId;

  @override
  LeaderboardAccountState build() => const LeaderboardAccountState(
    status: LeaderboardAccountStatus.initial,
    snapshot: LeaderboardAccountSnapshot(),
  );

  LeaderboardAccountState get accountState => state;
  set accountState(LeaderboardAccountState value) => state = value;

  Ref get providerRef => ref;
}

void _emit(LeaderboardAccountController c, LeaderboardAccountState next) {
  if (!c.providerRef.mounted) {
    return;
  }
  c.accountState = next;
}

LeaderboardOperationFailure _apiFailure(LeaderboardApiFailure failure) =>
    LeaderboardOperationFailure(api: failure);

LeaderboardOperationFailure _clientFailure(
  LeaderboardClientFailure failure, {
  String? detail,
}) => LeaderboardOperationFailure(client: failure, detail: detail);

void _emitClientFailure(
  LeaderboardAccountController c,
  LeaderboardClientFailure failure, {
  String? detail,
}) {
  final current = c.accountState;
  _emit(
    c,
    LeaderboardAccountState(
      status: current.status,
      snapshot: current.snapshot,
      failure: _clientFailure(failure, detail: detail),
      recoveryInfo: current.recoveryInfo,
    ),
  );
}

void _emitApiFailure(
  LeaderboardAccountController c,
  LeaderboardApiFailure failure,
) {
  final current = c.accountState;
  if (failure.isUnauthorized) {
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedOut,
        snapshot: const LeaderboardAccountSnapshot(),
        failure: _apiFailure(failure),
        recoveryInfo: current.recoveryInfo,
      ),
    );
    return;
  }
  _emit(
    c,
    LeaderboardAccountState(
      status: current.status,
      snapshot: _failureSnapshot(current, failure),
      failure: _apiFailure(failure),
      recoveryInfo: current.recoveryInfo,
    ),
  );
}

LeaderboardAccountSnapshot _failureSnapshot(
  LeaderboardAccountState current,
  LeaderboardApiFailure failure,
) {
  if (!failure.isPendingDeletion) {
    return current.snapshot;
  }
  return LeaderboardAccountSnapshot(
    me: current.me,
    pendingDeletion: true,
    purgeAfter: current.purgeAfter,
  );
}

LeaderboardAccountState _signedInState(
  LeaderboardAccountController c,
  LeaderboardMe me, {
  LeaderboardRecoveryInfo? recoveryInfo,
  LeaderboardOperationFailure? failure,
}) {
  final previous = c.accountState.snapshot;
  return LeaderboardAccountState(
    status: LeaderboardAccountStatus.signedIn,
    snapshot: LeaderboardAccountSnapshot(
      me: me,
      pendingDeletion: previous.pendingDeletion,
      purgeAfter: previous.purgeAfter,
    ),
    failure: failure,
    recoveryInfo: recoveryInfo ?? c.accountState.recoveryInfo,
  );
}
