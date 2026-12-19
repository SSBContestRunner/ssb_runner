import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

/// Public leaderboard and personal rank controller.
final leaderboardBoardControllerProvider =
    NotifierProvider<LeaderboardBoardController, LeaderboardBoardState>(
      LeaderboardBoardController.new,
    );

class LeaderboardBoardController extends Notifier<LeaderboardBoardState> {
  @override
  LeaderboardBoardState build() => const LeaderboardBoardState.idle();

  LeaderboardBoardState get boardState => state;
  set boardState(LeaderboardBoardState value) => state = value;
  Ref get providerRef => ref;

  void _emit(LeaderboardBoardState next) {
    if (!providerRef.mounted) {
      return;
    }
    boardState = next;
  }
}

/// Actions exposed to the public leaderboard and "my rank" UI.
extension LeaderboardBoardActions on LeaderboardBoardController {
  /// Reloads the first page and the caller's own rank for the window.
  Future<void> refresh() => _refresh(this);

  /// Appends the next cursor page; does nothing without a cursor.
  Future<void> loadMore() => _loadMore(this);

  /// Switches the selected window and reloads the first page.
  Future<void> selectWindow(LeaderboardWindow window) =>
      _selectWindow(this, window);
}

LeaderboardApi _boardApi(LeaderboardBoardController c) =>
    c.providerRef.read(leaderboardApiProvider);

LeaderboardBoardQuery _boardQuery(
  LeaderboardBoardController c, {
  String? cursor,
}) {
  final nowMs = c.providerRef
      .read(leaderboardWallClockProvider)()
      .millisecondsSinceEpoch;
  return LeaderboardBoardQuery(
    dimensions: _boardApi(c).fetchBoardDimensions(),
    windowKey: _windowKey(c.boardState.window, nowMs),
    cursor: cursor,
  );
}

String _windowKey(LeaderboardWindow window, int nowMs) {
  final keys = windowKeysForEndedAt(nowMs);
  return switch (window) {
    LeaderboardWindow.all => keys[0],
    LeaderboardWindow.week => keys[1],
    LeaderboardWindow.month => keys[2],
  };
}

Future<void> _refresh(LeaderboardBoardController c) async {
  final current = c.boardState;
  c._emit(
    LeaderboardBoardState(
      window: current.window,
      page: current.page,
      mine: current.mine,
      activity: const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.loading,
      ),
    ),
  );
  final api = _boardApi(c);
  final query = _boardQuery(c);
  final LeaderboardPage page;
  try {
    page = await api.fetchLeaderboard(query);
  } on LeaderboardApiFailure catch (failure) {
    c._emit(
      LeaderboardBoardState(
        window: current.window,
        page: current.page,
        mine: current.mine,
        activity: LeaderboardBoardActivity(
          status: LeaderboardBoardStatus.error,
          failure: LeaderboardOperationFailure(api: failure),
        ),
      ),
    );
    return;
  }
  LeaderboardMine? mine;
  LeaderboardOperationFailure? mineFailure;
  try {
    mine = await api.fetchMyRank(query);
  } on LeaderboardApiFailure catch (failure) {
    mineFailure = LeaderboardOperationFailure(api: failure);
  }
  c._emit(
    LeaderboardBoardState(
      window: current.window,
      page: page,
      mine: mine,
      activity: LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.loaded,
        mineFailure: mineFailure,
      ),
    ),
  );
}

Future<void> _loadMore(LeaderboardBoardController c) async {
  final current = c.boardState;
  final page = current.page;
  if (page == null || page.nextCursor == null || current.isLoadingMore) {
    return;
  }
  final cursor = page.nextCursor!;
  c._emit(
    LeaderboardBoardState(
      window: current.window,
      page: page,
      mine: current.mine,
      activity: const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.loadingMore,
      ),
    ),
  );
  final LeaderboardPage next;
  try {
    next = await _boardApi(c).fetchLeaderboard(_boardQuery(c, cursor: cursor));
  } on LeaderboardApiFailure catch (failure) {
    c._emit(
      LeaderboardBoardState(
        window: current.window,
        page: page,
        mine: current.mine,
        activity: LeaderboardBoardActivity(
          status: LeaderboardBoardStatus.error,
          failure: LeaderboardOperationFailure(api: failure),
        ),
      ),
    );
    return;
  }
  c._emit(
    LeaderboardBoardState(
      window: current.window,
      page: page.withMore(next),
      mine: current.mine,
      activity: const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.loaded,
      ),
    ),
  );
}

Future<void> _selectWindow(
  LeaderboardBoardController c,
  LeaderboardWindow window,
) async {
  c._emit(
    LeaderboardBoardState(
      window: window,
      page: null,
      mine: null,
      activity: const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.idle,
      ),
    ),
  );
  await _refresh(c);
}
