import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

import 'leaderboard_test_support.dart';

final DateTime _fixedWall = DateTime.utc(2026, 12, 16, 12);

Future<LeaderboardTestHarness> _harness() async {
  final harness = await createHarness(
    overrides: <Override>[
      leaderboardWallClockProvider.overrideWithValue(() => _fixedWall),
    ],
  );
  addTearDown(harness.dispose);
  return harness;
}

void main() {
  test('idle state exposes empty projections', () async {
    final h = await _harness();
    final state = h.boardState;
    expect(state.status, LeaderboardBoardStatus.idle);
    expect(state.window, LeaderboardWindow.all);
    expect(state.entries, isEmpty);
    expect(state.total, 0);
    expect(state.nextCursor, isNull);
    expect(state.hasMore, isFalse);
    expect(state.isLoading, isFalse);
    expect(state.isLoadingMore, isFalse);
    expect(state.isEmpty, isFalse);
    expect(state.failure, isNull);
    expect(state.mineFailure, isNull);
  });

  test('refresh loads the public page and the personal rank', () async {
    final h = await _harness();
    h.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson(total: 3));
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await h.board.refresh();
    expect(h.boardState.status, LeaderboardBoardStatus.loaded);
    expect(h.boardState.entries, hasLength(1));
    expect(h.boardState.entries.single.callsign, 'BI1QJQ');
    expect(h.boardState.total, 3);
    expect(h.boardState.mine?.rank, 1);
    expect(h.boardState.mine?.ranked, isTrue);
    expect(h.boardState.mineFailure, isNull);
    expect(h.boardState.isEmpty, isFalse);
    final keys = windowKeysForEndedAt(_fixedWall.millisecondsSinceEpoch);
    expect(h.api.boardQueries.single.windowKey, keys[0]);
    expect(h.api.mineQueries.single.windowKey, keys[0]);
    expect(h.api.boardQueries.single.dimensions.contestId, kContestId);
  });

  test('empty board is reported as loaded empty', () async {
    final h = await _harness();
    h.api.fetchLeaderboardHandler = (_) async => LeaderboardPage.fromJson(
      boardPageJson(entries: <Map<String, Object?>>[], total: 0),
    );
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson(ranked: false, rank: null));
    await h.board.refresh();
    expect(h.boardState.isEmpty, isTrue);
    expect(h.boardState.entries, isEmpty);
    expect(h.boardState.mine?.ranked, isFalse);
  });

  test('page failure sets error and keeps the previous page', () async {
    final h = await _harness();
    h.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson());
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await h.board.refresh();
    h.api.fetchLeaderboardHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 503,
          code: 'service_frozen',
        );
    await h.board.refresh();
    expect(h.boardState.status, LeaderboardBoardStatus.error);
    expect(h.boardState.failure?.code, 'service_frozen');
    expect(h.boardState.entries, hasLength(1));
  });

  test('mine 401 keeps the public page and records mine failure', () async {
    final h = await _harness();
    h.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson());
    h.api.fetchMyRankHandler = (_) async => throw const LeaderboardApiFailure(
      statusCode: 401,
      code: 'unauthorized',
    );
    await h.board.refresh();
    expect(h.boardState.status, LeaderboardBoardStatus.loaded);
    expect(h.boardState.entries, hasLength(1));
    expect(h.boardState.mine, isNull);
    expect(h.boardState.mineFailure?.code, 'unauthorized');
  });

  test(
    'loadMore follows the cursor and appends without client ranking',
    () async {
      final h = await _harness();
      final pageTwo = boardPageJson(
        entries: <Map<String, Object?>>[
          boardEntryJson(rank: 2, publicId: 'pb_2', callsign: null),
        ],
        total: 2,
      );
      h.api.fetchLeaderboardHandler = (query) async => LeaderboardPage.fromJson(
        query.cursor == null
            ? boardPageJson(nextCursor: 'cursor-1', total: 2)
            : pageTwo,
      );
      h.api.fetchMyRankHandler = (_) async =>
          LeaderboardMine.fromJson(mineJson());
      await h.board.refresh();
      expect(h.boardState.hasMore, isTrue);
      expect(h.boardState.nextCursor, 'cursor-1');
      await h.board.loadMore();
      expect(h.boardState.entries, hasLength(2));
      expect(h.boardState.entries.last.rank, 2);
      expect(h.boardState.entries.last.callsign, isNull);
      expect(h.boardState.hasMore, isFalse);
      expect(h.boardState.status, LeaderboardBoardStatus.loaded);
      expect(h.api.boardQueries, hasLength(2));
      expect(h.api.boardQueries.last.cursor, 'cursor-1');
      await h.board.loadMore();
      expect(h.api.boardQueries, hasLength(2));
    },
  );

  test('loadMore is single-flight and ignores calls without a page', () async {
    final h = await _harness();
    await h.board.loadMore();
    expect(h.api.calls, isEmpty);

    h.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson(nextCursor: 'cursor-1'));
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await h.board.refresh();
    final completer = Completer<LeaderboardPage>();
    h.api.fetchLeaderboardHandler = (_) => completer.future;
    final pending = h.board.loadMore();
    expect(h.boardState.status, LeaderboardBoardStatus.loadingMore);
    expect(h.boardState.isLoadingMore, isTrue);
    await h.board.loadMore();
    expect(h.api.boardQueries, hasLength(2));
    completer.complete(
      LeaderboardPage.fromJson(<String, Object?>{
        'boardKey': 'lb1:board',
        'windowKey': 'all',
        'total': 2,
        'nextCursor': null,
        'entries': <Map<String, Object?>>[boardEntryJson(rank: 2)],
      }),
    );
    await pending;
    expect(h.boardState.entries, hasLength(2));
  });

  test(
    'loadMore failure keeps existing entries and surfaces the error',
    () async {
      final h = await _harness();
      h.api.fetchLeaderboardHandler = (_) async =>
          LeaderboardPage.fromJson(boardPageJson(nextCursor: 'cursor-1'));
      h.api.fetchMyRankHandler = (_) async =>
          LeaderboardMine.fromJson(mineJson());
      await h.board.refresh();
      h.api.fetchLeaderboardHandler = (_) async =>
          throw const LeaderboardApiFailure(
            statusCode: 429,
            code: 'rate_limited',
            details: LeaderboardApiFailureDetails(retryAfterSeconds: 5),
          );
      await h.board.loadMore();
      expect(h.boardState.status, LeaderboardBoardStatus.error);
      expect(h.boardState.failure?.code, 'rate_limited');
      expect(h.boardState.failure?.retryAfterSeconds, 5);
      expect(h.boardState.entries, hasLength(1));
    },
  );

  test('selectWindow resolves week and month keys and reloads', () async {
    final h = await _harness();
    h.api.fetchLeaderboardHandler = (_) async =>
        LeaderboardPage.fromJson(boardPageJson());
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    final keys = windowKeysForEndedAt(_fixedWall.millisecondsSinceEpoch);
    await h.board.selectWindow(LeaderboardWindow.week);
    expect(h.boardState.window, LeaderboardWindow.week);
    expect(h.api.boardQueries.last.windowKey, keys[1]);
    await h.board.selectWindow(LeaderboardWindow.month);
    expect(h.boardState.window, LeaderboardWindow.month);
    expect(h.api.boardQueries.last.windowKey, keys[2]);
    expect(h.boardState.entries, hasLength(1));
  });

  test('disposed board controller ignores late responses', () async {
    final h = await createHarness(
      overrides: <Override>[
        leaderboardWallClockProvider.overrideWithValue(() => _fixedWall),
      ],
    );
    final completer = Completer<LeaderboardPage>();
    h.api.fetchLeaderboardHandler = (_) => completer.future;
    h.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    final pending = h.board.refresh();
    await Future<void>.delayed(Duration.zero);
    h.container.dispose();
    completer.complete(LeaderboardPage.fromJson(boardPageJson()));
    await pending;
    expect(completer.isCompleted, isTrue);
    await h.database.close();
  });

  test('refresh with a null endpoint records endpointNotConfigured', () async {
    final h = await createHarness(
      apiOverride: LeaderboardApiClient(http: FakeTransport(), endpoint: null),
      overrides: <Override>[
        leaderboardWallClockProvider.overrideWithValue(() => _fixedWall),
      ],
    );
    addTearDown(h.dispose);

    await h.board.refresh();

    expect(h.boardState.status, LeaderboardBoardStatus.error);
    expect(h.boardState.failure?.api?.isEndpointNotConfigured, isTrue);
    expect(h.boardState.failure?.api?.statusCode, 0);
    expect(h.boardState.entries, isEmpty);
  });

  test('loadMore with a null endpoint records endpointNotConfigured', () async {
    final h = await createHarness(
      apiOverride: LeaderboardApiClient(http: FakeTransport(), endpoint: null),
      overrides: <Override>[
        leaderboardWallClockProvider.overrideWithValue(() => _fixedWall),
      ],
    );
    addTearDown(h.dispose);
    final page = LeaderboardPage.fromJson(
      boardPageJson(nextCursor: 'cursor-1'),
    );
    h.board.boardState = LeaderboardBoardState(
      window: LeaderboardWindow.all,
      page: page,
      mine: null,
      activity: const LeaderboardBoardActivity(
        status: LeaderboardBoardStatus.loaded,
      ),
    );

    await h.board.loadMore();

    expect(h.boardState.status, LeaderboardBoardStatus.error);
    expect(h.boardState.failure?.api?.isEndpointNotConfigured, isTrue);
    expect(h.boardState.page, same(page));
  });
}
