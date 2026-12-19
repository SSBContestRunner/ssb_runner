import 'package:ssb_runner/state/leaderboard/leaderboard_api.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';

/// Loading lifecycle of the public leaderboard page.
enum LeaderboardBoardStatus { idle, loading, loaded, loadingMore, error }

/// Transient activity and failures of the board request.
class LeaderboardBoardActivity {
  const new({required this.status, this.failure, this.mineFailure});

  final LeaderboardBoardStatus status;
  final LeaderboardOperationFailure? failure;
  final LeaderboardOperationFailure? mineFailure;
}

/// Immutable public leaderboard state read by the UI.
class LeaderboardBoardState {
  const new({
    required this.window,
    required this.page,
    required this.mine,
    required this.activity,
  });

  /// Initial state before the first refresh.
  const new idle()
    : window = LeaderboardWindow.all,
      page = null,
      mine = null,
      activity = const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.idle,
      );

  final LeaderboardWindow window;
  final LeaderboardPage? page;
  final LeaderboardMine? mine;
  final LeaderboardBoardActivity activity;

  LeaderboardBoardStatus get status => activity.status;
  LeaderboardOperationFailure? get failure => activity.failure;
  LeaderboardOperationFailure? get mineFailure => activity.mineFailure;
  List<LeaderboardEntry> get entries =>
      page?.entries ?? const <LeaderboardEntry>[];
  int get total => page?.total ?? 0;
  String? get nextCursor => page?.nextCursor;
  bool get hasMore => nextCursor != null;
  bool get isLoading => status == LeaderboardBoardStatus.loading;
  bool get isLoadingMore => status == LeaderboardBoardStatus.loadingMore;
  bool get isEmpty =>
      status == LeaderboardBoardStatus.loaded && entries.isEmpty;
}
