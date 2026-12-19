import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_board_tab.dart';

import 'leaderboard_ui_test_support.dart';

LeaderboardPage _page(
  List<Map<String, Object?>> entries, {
  String? nextCursor,
  int total = 1,
}) => LeaderboardPage.fromJson(
  boardPageJson(entries: entries, nextCursor: nextCursor, total: total),
);

Map<String, Object?> _entry(
  int rank, {
  String? callsign = 'BI1QJQ',
  bool verified = false,
  String? continent = 'AS',
  int? bestQso = 10,
  int? bestEndedAt = 1767225600000,
}) {
  final json = boardEntryJson(rank: rank, callsign: callsign);
  return <String, Object?>{
    ...json,
    'callsignVerified': verified,
    'continent': continent,
    'bestQso': bestQso,
    'bestEndedAt': bestEndedAt,
  };
}

Future<LeaderboardUiHarness> _signedInHarness({bool refresh = true}) async {
  final harness = await createUiHarness();
  if (refresh) {
    signInNative(harness);
    await harness.state.account.refresh();
  }
  return harness;
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('shows loading then the first page and my rank', (tester) async {
    final harness = await _signedInHarness();
    final pageCompleter = Completer<LeaderboardPage>();
    harness.api.fetchLeaderboardHandler = (_) => pageCompleter.future;
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await harness.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    pageCompleter.complete(_page([_entry(1)]));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardMineTitle), findsOneWidget);
    expect(find.text(en.leaderboardMineRanked(1, 1, 3)), findsOneWidget);
    expect(find.text('BI1QJQ'), findsOneWidget);
  });

  testWidgets('renders rows, verified badges, anonymous rows and windows', (
    tester,
  ) async {
    final harness = await _signedInHarness();
    harness.api.fetchLeaderboardHandler = (_) async => _page([
      _entry(1),
      _entry(2, callsign: 'K1AAA', verified: true, continent: null),
      _entry(
        3,
        callsign: null,
        continent: null,
        bestQso: null,
        bestEndedAt: null,
      ),
    ], total: 3);
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await harness.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardRunsTitle), findsOneWidget);
    expect(find.text('BI1QJQ'), findsOneWidget);
    expect(find.text(en.leaderboardUnverifiedBadge), findsOneWidget);
    expect(find.text('K1AAA'), findsOneWidget);
    expect(find.text(en.leaderboardVerifiedBadge), findsOneWidget);
    expect(find.text(en.leaderboardAnonymous), findsOneWidget);
    expect(find.text('AS'), findsOneWidget);
    expect(find.text(en.leaderboardFooterHonesty), findsOneWidget);
    expect(find.textContaining('Score 10.00'), findsWidgets);

    await tester.tap(find.byKey(const Key('leaderboardWindowweekChip')));
    await tester.pumpAndSettle();
    expect(harness.api.boardQueries.last.windowKey, startsWith('week:'));
    await tester.tap(find.byKey(const Key('leaderboardWindowmonthChip')));
    await tester.pumpAndSettle();
    expect(harness.api.boardQueries.last.windowKey, startsWith('month:'));
    await tester.tap(find.byKey(const Key('leaderboardWindowallChip')));
    await tester.pumpAndSettle();
    expect(harness.api.boardQueries.last.windowKey, 'all');
    final requestsBeforeRefresh = harness.api.boardQueries.length;
    await tester.tap(find.byKey(const Key('leaderboardRefreshButton')));
    await tester.pumpAndSettle();
    expect(harness.api.boardQueries, hasLength(requestsBeforeRefresh + 1));
  });

  testWidgets('loads more pages and shows the unranked state', (tester) async {
    final harness = await _signedInHarness();
    var calls = 0;
    final secondPage = Completer<LeaderboardPage>();
    harness.api.fetchLeaderboardHandler = (_) {
      calls++;
      if (calls == 1) {
        return Future<LeaderboardPage>.syncValue(
          _page([_entry(1)], nextCursor: 'cursor-1', total: 2),
        );
      }
      return secondPage.future;
    };
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson(ranked: false, rank: null));
    await harness.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardMineUnranked), findsOneWidget);
    expect(find.byKey(const Key('leaderboardLoadMoreButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardLoadMoreButton')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    secondPage.complete(_page([_entry(2, callsign: 'K1AAA')], total: 2));
    await tester.pumpAndSettle();
    expect(find.text('K1AAA'), findsOneWidget);
    expect(find.byKey(const Key('leaderboardLoadMoreButton')), findsNothing);
    expect(harness.api.boardQueries.last.cursor, 'cursor-1');
  });

  testWidgets('shows the empty board and signed-out mine prompt', (
    tester,
  ) async {
    final signedOut = await _signedInHarness(refresh: false);
    signedOut.api.fetchLeaderboardHandler = (_) async => _page([], total: 0);
    signedOut.api.fetchMyRankHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 401,
          code: LeaderboardErrorCodes.unauthorized,
        );
    await signedOut.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardEmpty), findsOneWidget);
    expect(find.text(en.leaderboardMineSignIn), findsOneWidget);
  });

  testWidgets('shows mine failure while keeping the board rows', (
    tester,
  ) async {
    final signedIn = await _signedInHarness();
    signedIn.api.fetchLeaderboardHandler = (_) async => _page([_entry(1)]);
    signedIn.api.fetchMyRankHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 429,
          code: LeaderboardErrorCodes.rateLimited,
          details: LeaderboardApiFailureDetails(retryAfterSeconds: 4),
        );
    await signedIn.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardFailureRateLimited(4)), findsOneWidget);
    expect(find.text('BI1QJQ'), findsOneWidget);
  });

  testWidgets('shows board errors and retries successfully', (tester) async {
    final harness = await _signedInHarness();
    var first = true;
    harness.api.fetchLeaderboardHandler = (_) async {
      if (first) {
        first = false;
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
      }
      return _page([_entry(1)]);
    };
    harness.api.fetchMyRankHandler = (_) async =>
        LeaderboardMine.fromJson(mineJson());
    await harness.pump(tester, const Scaffold(body: LeaderboardBoardTab()));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardErrorLoad), findsOneWidget);
    expect(find.text(en.leaderboardFailureOffline), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardBoardRetryButton')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('leaderboardBoardRetryButton')));
    await tester.pumpAndSettle();
    expect(find.text(en.leaderboardErrorLoad), findsNothing);
    expect(find.text('BI1QJQ'), findsOneWidget);
  });
}
