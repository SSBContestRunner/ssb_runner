import 'dart:async';

import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

import '../../state/leaderboard/leaderboard_test_support.dart';

export '../../state/leaderboard/leaderboard_test_support.dart';

class LeaderboardUiHarness {
  new(this._harness);

  final LeaderboardTestHarness _harness;

  LeaderboardTestHarness get state => _harness;
  ProviderContainer get container => _harness.container;
  FakeLeaderboardApi get api => _harness.api;
  FakeCredentialStore get store => _harness.store;
  FakeMonotonicClock get clock => _harness.clock;
  ManualScheduler get scheduler => _harness.scheduler;
  FakeAudioPort get audio => _harness.audio;
  MemoryLeaderboardPendingStore get pending => _harness.pendingStore;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    Size size = const Size(900, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pump();
  }
}

Future<LeaderboardUiHarness> createUiHarness({
  bool web = false,
  LeaderboardPoolLoader? poolLoader,
  LeaderboardLatencyLoader? latencyLoader,
  RankedJournal? journal,
  bool unconfiguredEndpoint = false,
}) async {
  final harness = await createHarness(
    web: web,
    poolLoader: poolLoader,
    latencyLoader: latencyLoader,
    journalOverride: journal,
    unconfiguredEndpoint: unconfiguredEndpoint,
  );
  addTearDown(harness.dispose);
  return LeaderboardUiHarness(harness);
}

/// Journal whose writes stay pending until [gate] completes.
class SlowLeaderboardJournal extends RankedJournal {
  new(this.gate)
    : super(AppDatabase(LazyDatabase(() async => throw StateError('unused'))));

  final Completer<void> gate;
  int _servedCalls = 0;

  @override
  Future<void> answer({required String runId, required RankedAnswer event}) =>
      gate.future;

  @override
  Future<void> served({required String runId, required RankedServed event}) {
    _servedCalls++;
    if (_servedCalls <= 1) {
      return Future<void>.value();
    }
    return gate.future;
  }
}

Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 20,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var index = 0; index < maxPumps; index++) {
    if (finder.evaluate().isNotEmpty) {
      return;
    }
    await tester.pump(step);
  }
  expect(finder, findsWidgets);
}

Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 20,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var index = 0; index < maxPumps; index++) {
    if (finder.evaluate().isEmpty) {
      return;
    }
    await tester.pump(step);
  }
  expect(finder, findsNothing);
}

/// Seeds native bearer credentials and `/me` for signed-in UI tests.
void signInNative(LeaderboardUiHarness harness, {LeaderboardMe? me}) {
  seedNativeCredentials(harness.store);
  configureHappyMe(harness.api, me: me);
}

void configureRegistration(FakeLeaderboardApi api, {String? token}) {
  api
    ..fetchChallengeHandler = (_) async {
      return const LeaderboardChallenge(
        challenge: 'pow-challenge',
        expiresAt: 1767225600000,
        difficultyBits: 0,
      );
    }
    ..registerHandler = (_) async {
      return LeaderboardAuthResult(
        playerId: 'pl_0123456789abcdef0123456789abcdef',
        publicId: 'pb_0123456789abcdef0123456789abcdef',
        recoveryCode: 'RECOVERY-1',
        token: token,
      );
    };
}

void configureHappyTicketFlow(
  LeaderboardUiHarness harness, {
  LeaderboardSubmitResult? submitResult,
}) {
  final pack = testPack();
  final ticket = testTicket(pack: pack);
  harness.api.issueTicketHandler = (_) async => ticket;
  harness.api.startTicketHandler = (_) async => testStartResult(ticket: ticket);
  harness.api.abandonTicketHandler = (ticketId, reason, precheckReason) async =>
      AbandonTicketResult(
        ticketId: ticketId,
        status: 'consumed',
        consumedReason: 'abandoned',
        statusCode: 202,
      );
  harness.api.submitResultHandler = (_, _) async =>
      submitResult ?? settledResult();
}

LeaderboardSubmitResult settledResult({
  int score = 12,
  int qso = 2,
  double normalized = 0.14,
  String status = 'verified',
  String? rejectReason,
}) {
  return LeaderboardSubmitResult(
    outcome: LeaderboardSubmitOutcome.settled,
    settled: LeaderboardSettledAck(
      runResult: testRunResult(
        verifiedScore: score,
        verifiedQsoCount: qso,
        normalizedScore: normalized,
        status: status,
        rejectReason: rejectReason,
      ),
      duplicate: false,
    ),
  );
}

Future<void> finishRun(LeaderboardUiHarness harness) async {
  harness.clock.value =
      harness.state.runState.anchor!.localAnchorMs + kDurationMs;
  await harness.state.run.handleTick();
}

class DeferredPoolLoader implements LeaderboardPoolLoader {
  new(this.completer);

  final Completer<List<PoolEntry>> completer;

  @override
  Future<List<PoolEntry>> load() => completer.future;
}

class DeferredLatencyLoader implements LeaderboardLatencyLoader {
  new(this.completer);

  final Completer<ContentLatencyManifest> completer;

  @override
  Future<ContentLatencyManifest> load() => completer.future;
}
