import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart' show PhonicType;
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

import '../helpers/qso_result_fixture.dart';
import '../helpers/riverpod_test_harness.dart';
import '../ui/qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(resetReplayAudioStub);

  test('a replay that is still playing can be stopped again', () async {
    final session = await _Session.create();

    session.notifier.play(_row());
    await pumpEventQueue();

    expect(session.state.playingId, 1);
    expect(session.player.played, hasLength(1));

    session.notifier.play(_row());
    await pumpEventQueue();

    expect(session.state.playingId, isNull);
    expect(session.state.notice?.kind, QsoVoiceReplayNoticeKind.stopped);
    expect(session.state.notice?.fromCall, 'K1ABC');
    expect(session.player.interruptCalls, 1);
    expect(session.player.finishCalls, 1);
  });

  test(
    'a second row interrupts the first one and reports both calls',
    () async {
      final session = await _Session.create();

      session.notifier.play(_row());
      await pumpEventQueue();
      session.notifier.play(_row(id: 2, call: 'JA1XYZ'));
      await pumpEventQueue();

      final notice = session.state.notice;
      expect(session.state.playingId, 2);
      expect(notice?.kind, QsoVoiceReplayNoticeKind.interrupted);
      expect(notice?.fromCall, 'K1ABC');
      expect(notice?.toCall, 'JA1XYZ');
      expect(session.player.interruptCalls, 1);
    },
  );

  test('a running session drops the replay UI without a notice', () async {
    final session = await _Session.create();

    session.notifier.play(_row());
    await pumpEventQueue();
    expect(session.state.playingId, 1);

    // A training run took the player over.
    session.pushPhase(ContestSessionPhase.running);
    await pumpEventQueue();

    expect(session.state.playingId, isNull);
    expect(session.state.notice, isNull);
    expect(
      session.player.finishCalls,
      0,
      reason: 'the contest owns the player now',
    );
    expect(
      session.player.interruptCalls,
      0,
      reason: 'abandoning must not touch the queue either',
    );
  });

  test('an idle phase while idle does not disturb the replay', () async {
    final session = await _Session.create();

    session.pushPhase(ContestSessionPhase.idle);
    await pumpEventQueue();
    session.notifier.play(_row());
    await pumpEventQueue();

    expect(session.state.playingId, 1);
    expect(session.player.finishCalls, 0);
    expect(session.player.interruptCalls, 0);
  });

  test('rows without replay metadata never reach the service', () async {
    final session = await _Session.create();

    session.notifier.play(_row(accentDir: null));
    await pumpEventQueue();

    expect(session.player.played, isEmpty);
    expect(session.state.playingId, isNull);
    expect(session.player.prepareCalls, 0);
  });

  test('a replayable row with partial metadata is skipped on play', () async {
    final session = await _Session.create();

    // The row claims to be replayable but the legacy export lost the phonic
    // directories, so the request cannot be built.
    session.notifier.play(
      qsoResultFixture(
        id: 9,
        call: 'K1ABD',
        callCorrect: false,
        exchange: '002',
        utc: '00:00:10',
        corrections: 'K1ABC',
        correctCall: 'K1ABC',
        correctExchange: '002',
        phonicTypeId: 'standard',
        hasCorrection: true,
        canReplay: true,
      ),
    );
    await pumpEventQueue();

    expect(session.player.played, isEmpty);
    expect(session.state.playingId, isNull);
    expect(session.player.prepareCalls, 0);
  });

  test(
    'the notifier builds its own service from the contest manager',
    () async {
      final session = await _Session.create();

      // Building the provider is what constructs the replay service.
      session.notifier;
      session.container.dispose();

      expect(
        session.player.finishCalls,
        0,
        reason: 'disposal must not stop a player that never started',
      );
      expect(session.player.played, isEmpty);
    },
  );

  test('an unusable audio engine finishes the row without composing', () async {
    final session = await _Session.create(audioReady: false);

    session.notifier.play(_row());
    await pumpEventQueue();

    expect(session.player.played, isEmpty);
    expect(session.player.prepareCalls, 0);
    expect(session.state.playingId, isNull);
    expect(
      session.player.finishCalls,
      0,
      reason: 'nothing was prepared, so there is nothing to tear down',
    );
  });

  test('an empty composition returns the button to the idle state', () async {
    final session = await _Session.create();
    session.harness.loader.callPcm = const <int>[];

    session.notifier.play(_row());
    await pumpEventQueue();

    expect(session.player.played, isEmpty);
    expect(session.state.playingId, isNull);
    expect(session.player.finishCalls, 1);
  });

  test('the composed request uses the contest spoken exchange', () async {
    final session = await _Session.create();

    session.notifier.play(_row());
    await pumpEventQueue();

    final loads = session.harness.loader.callsignLoads;
    expect(loads.first.text, 'K1ABC');
    expect(
      loads[1].text,
      'zero zero 002',
      reason: 'the exchange is spoken through the contest type',
    );
    expect(loads.first.accentDir, 'US');
    expect(session.player.prepareCalls, 1);
  });

  test('a saved accent wins over the current fixed-accent setting', () async {
    final session = await _Session.create();

    // The replay repeats what the operator originally heard, even after the
    // setting changed to a different fixed accent.
    session.harness.settings.incomingAccent = IncomingAccent.japan;
    session.notifier.play(_row(accentDir: 'UK'));
    await pumpEventQueue();

    expect(
      session.harness.loader.callsignLoads.map((load) => load.accentDir),
      everyElement('UK'),
    );
  });

  test('a replay that ends on its own clears the playing row', () async {
    final session = await _Session.create();

    session.notifier.play(_row());
    await pumpEventQueue();
    expect(session.state.playingId, 1);

    session.player.endPlayback();
    await pumpEventQueue();

    expect(session.state.playingId, isNull);
    expect(session.state.notice, isNull);
    expect(session.player.finishCalls, 1);
  });

  test('a row that cannot be replayed is ignored', () async {
    final session = await _Session.create();

    session.notifier.play(_row(sessionIdle: false));
    await pumpEventQueue();

    expect(session.state.playingId, isNull);
    expect(session.player.played, isEmpty);
  });

  test('an unknown phonic type id falls back to the standard one', () async {
    final service = FakeReplayService();
    final session = await _Session.create(service: service);

    session.notifier.play(_row(phonicType: 'not-a-phonic-type'));
    await pumpEventQueue();

    expect(
      service.requests.single.phonicType,
      PhonicType.standard,
      reason: 'a stored id the enum no longer knows must not break the replay',
    );
  });

  test('disposing the container after a replay does not throw', () async {
    final session = await _Session.create();
    session.notifier.play(_row());
    await pumpEventQueue();
    expect(session.state.playingId, 1);

    // `QsoVoiceReplayNotifier` used to read `sessionPhaseProvider` inside its
    // own `ref.onDispose`, which Riverpod 3 rejects. Disposing here would
    // surface that as an assertion.
    await expectLater(
      Future<void>.sync(session.container.dispose),
      completes,
      reason: 'teardown must not read a provider inside onDispose',
    );
    expect(
      session.player.finishCalls,
      1,
      reason: 'an idle container tears the replay environment down',
    );
  });

  test('a phase switch during audio initialization abandons once and ignores '
      'the stale completion', () async {
    final service = FakeReplayService();
    final session = await _Session.create(service: service);
    final gate = Completer<void>();
    resetAudioBootstrapForTesting();
    debugAudioBootstrapHooks = AudioBootstrapHooks(init: () => gate.future);
    addTearDown(resetAudioBootstrapForTesting);

    session.notifier.play(_row());
    await pumpEventQueue();
    expect(session.state.playingId, 1);
    expect(service.prepareCalls, 0);

    session.pushPhase(ContestSessionPhase.running);
    await pumpEventQueue();
    expect(session.state.playingId, isNull);
    expect(service.abandonCalls, 1);

    gate.complete();
    await pumpEventQueue();
    expect(service.abandonCalls, 1, reason: 'no double abandon');
    expect(service.prepareCalls, 0);
    expect(service.requests, isEmpty);
    expect(service.isPlaying, isFalse);
  });

  test(
    'a phase switch during composition is caught by token invalidation',
    () async {
      final service = _DelayedComposeService();
      final session = await _Session.create(service: service);

      session.notifier.play(_row());
      await pumpEventQueue();
      expect(service.requests, hasLength(1));
      expect(service.prepareCalls, 1);
      expect(session.state.playingId, 1);

      session.pushPhase(ContestSessionPhase.running);
      await pumpEventQueue();
      expect(session.state.playingId, isNull);
      expect(service.abandonCalls, 1);

      service.gate.complete();
      await pumpEventQueue();
      expect(service.abandonCalls, 1, reason: 'must not abandon twice');
      expect(service.isPlaying, isFalse);
      expect(session.state.playingId, isNull);
    },
  );
}

class _DelayedComposeService extends FakeReplayService {
  final Completer<void> gate = Completer<void>();

  @override
  Future<Uint8List> compose(QsoVoiceReplayRequest request) async {
    requests.add(request);
    await gate.future;
    return Uint8List.fromList(pcm);
  }
}

QsoResult _row({
  int id = 1,
  String call = 'K1ABC',
  String? accentDir = 'US',
  String? phonicType = 'standard',
  bool sessionIdle = true,
}) {
  return qsoResultsFromRecords([
    replayableRecord(
      id: id,
      callsignCorrect: call,
      accentDir: accentDir,
      phonicType: phonicType,
    ),
  ], sessionIdle: sessionIdle).single;
}

class _Session {
  new({required this.container, required this.harness, required this.phase});

  static Future<_Session> create({
    bool audioReady = true,
    QsoVoiceReplayService? service,
  }) async {
    stubReplayAudioReady(ready: audioReady);
    final settings = await createTestSettings();
    final loader = FakeReplayAudioLoader();
    final player = FakeReplayAudioPlayer();
    final harness = _Harness(
      settings: settings,
      loader: loader,
      player: player,
      manager: ReplayTestManager(
        contestDataManager: buildTestDataManager(
          settings,
          audioLoader: loader,
          audioPlayer: player,
        ),
      )..contestType = FakeContestType(),
    );
    addTearDown(harness.dispose);

    final phase = FakeSessionPhaseNotifier(ContestSessionPhase.idle);
    // A notifier can only take a new state once it was built, so the phase is
    // read once up front.
    final container = createTestContainer(
      overrides: [
        contestManagerProvider.overrideWithValue(harness.manager),
        sessionPhaseProvider.overrideWith(() => phase),
        if (service != null)
          qsoVoiceReplayServiceProvider.overrideWithValue(service),
      ],
    )..read(sessionPhaseProvider);
    return _Session(container: container, harness: harness, phase: phase);
  }

  final ProviderContainer container;
  final _Harness harness;
  final FakeSessionPhaseNotifier phase;

  FakeReplayAudioPlayer get player => harness.player;

  QsoVoiceReplayNotifier get notifier =>
      container.read(qsoVoiceReplayProvider.notifier);

  QsoVoiceReplayState get state => container.read(qsoVoiceReplayProvider);

  void pushPhase(ContestSessionPhase value) => phase.setPhase(value);
}

class _Harness {
  new({
    required this.settings,
    required this.loader,
    required this.player,
    required this.manager,
  });

  final AppSettings settings;
  final FakeReplayAudioLoader loader;
  final FakeReplayAudioPlayer player;
  final ReplayTestManager manager;

  void dispose() {
    manager.dispose();
    player.endPlayback();
  }
}
