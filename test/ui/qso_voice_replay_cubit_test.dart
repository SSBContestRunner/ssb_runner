import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_cubit.dart';

import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('a replay that is still playing can be stopped again', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();

    expect(cubit.state.playingId, 1);
    expect(harness.service.requests, hasLength(1));

    cubit.play(_row());
    await pumpEventQueue();

    expect(cubit.state.playingId, isNull);
    expect(cubit.state.notice?.kind, QsoVoiceReplayNoticeKind.stopped);
    expect(cubit.state.notice?.fromCall, 'K1ABC');
    expect(harness.service.interruptCalls, 1);
    expect(harness.service.finishCalls, 1);
  });

  test(
    'a second row interrupts the first one and reports both calls',
    () async {
      final harness = await _Harness.create();
      addTearDown(harness.dispose);
      final cubit = harness.cubit();
      addTearDown(cubit.close);

      cubit.play(_row());
      await pumpEventQueue();
      cubit.play(_row(id: 2, call: 'JA1XYZ'));
      await pumpEventQueue();

      final notice = cubit.state.notice;
      expect(cubit.state.playingId, 2);
      expect(notice?.kind, QsoVoiceReplayNoticeKind.interrupted);
      expect(notice?.fromCall, 'K1ABC');
      expect(notice?.toCall, 'JA1XYZ');
      expect(harness.service.interruptCalls, 1);
    },
  );

  test('a running session drops the replay UI without a notice', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();
    expect(cubit.state.playingId, 1);

    // A training run took the player over.
    harness.pushPhase(ContestSessionPhase.running);
    await pumpEventQueue();

    expect(cubit.state.playingId, isNull);
    expect(cubit.state.notice, isNull);
    expect(harness.service.abandonCalls, 1);
    expect(
      harness.service.finishCalls,
      0,
      reason: 'the contest owns the player now',
    );
  });

  test('an idle phase while idle does not disturb the replay', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    harness.pushPhase(ContestSessionPhase.idle);
    await pumpEventQueue();
    cubit.play(_row());
    await pumpEventQueue();

    expect(cubit.state.playingId, 1);
    expect(harness.service.abandonCalls, 0);
  });

  test('rows without replay metadata never reach the service', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row(accentDir: null));
    await pumpEventQueue();

    expect(harness.service.requests, isEmpty);
    expect(cubit.state.playingId, isNull);
    expect(harness.service.prepareCalls, 0);
  });

  test('a replayable row with partial metadata is skipped on play', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    // The row claims to be replayable but the legacy export lost the phonic
    // directories, so the request cannot be built.
    cubit.play(
      QsoResult(
        id: 9,
        call: QsoResultField(data: 'K1ABD', isCorrect: false),
        exchange: QsoResultField(data: '002', isCorrect: true),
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

    expect(harness.service.requests, isEmpty);
    expect(cubit.state.playingId, isNull);
    expect(harness.service.prepareCalls, 0);
  });

  test('the cubit builds its own service when none is injected', () async {
    final harness = await _Harness.create();

    final cubit = QsoVoiceReplayCubit(
      contestManager: harness.manager,
      audioLoader: harness.manager.audioLoader,
      audioPlayer: harness.manager.audioPlayer,
    );
    await cubit.close();

    expect(cubit.isClosed, isTrue);
  });

  test('an unusable audio engine finishes the row without composing', () async {
    final harness = await _Harness.create(audioReady: false);
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();

    expect(harness.service.requests, isEmpty);
    expect(cubit.state.playingId, isNull);
    expect(harness.service.finishCalls, 1);
  });

  test('an empty composition returns the button to the idle state', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    harness.service.pcm = const <int>[];
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();

    expect(harness.service.requests, hasLength(1));
    expect(cubit.state.playingId, isNull);
    expect(harness.service.finishCalls, 1);
  });

  test('an unknown phonic type id falls back to the standard one', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row(phonicType: 'not-a-phonic-type'));
    await pumpEventQueue();

    expect(harness.service.requests.single.phonicType, PhonicType.standard);
  });

  test('the composed request uses the contest spoken exchange', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();

    final request = harness.service.requests.single;
    expect(request.callsign, 'K1ABC');
    expect(request.exchangeAudioText, 'zero zero 002');
    expect(request.accentDir, 'US');
    expect(harness.service.prepareCalls, 1);
  });

  test('a saved accent wins over the current fixed-accent setting', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    // The replay repeats what the operator originally heard, even after the
    // setting changed to a different fixed accent.
    harness.settings.incomingAccent = IncomingAccent.japan;
    cubit.play(_row(accentDir: 'UK'));
    await pumpEventQueue();

    expect(harness.service.requests.single.accentDir, 'UK');
  });

  test('a replay that ends on its own clears the playing row', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row());
    await pumpEventQueue();
    expect(cubit.state.playingId, 1);

    harness.service.endPlayback();
    await pumpEventQueue();

    expect(cubit.state.playingId, isNull);
    expect(cubit.state.notice, isNull);
    expect(harness.service.finishCalls, 1);
  });

  test('a row that cannot be replayed is ignored', () async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final cubit = harness.cubit();
    addTearDown(cubit.close);

    cubit.play(_row(sessionIdle: false));
    await pumpEventQueue();

    expect(cubit.state.playingId, isNull);
    expect(harness.service.requests, isEmpty);
  });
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

class _Harness {
  new({
    required this.settings,
    required this.manager,
    required this.service,
    required this.audioReady,
  });

  static Future<_Harness> create({bool audioReady = true}) async {
    final settings = await createTestSettings();
    final manager = ReplayTestManager(
      contestDataManager: buildTestDataManager(settings),
    )..contestType = FakeContestType();
    return _Harness(
      settings: settings,
      manager: manager,
      service: FakeReplayService(),
      audioReady: audioReady,
    );
  }

  final AppSettings settings;
  final ReplayTestManager manager;
  final FakeReplayService service;
  final bool audioReady;

  QsoVoiceReplayCubit cubit() => QsoVoiceReplayCubit(
    contestManager: manager,
    audioLoader: manager.audioLoader,
    audioPlayer: manager.audioPlayer,
    service: service,
    ensureAudioReady: () async => audioReady,
  );

  void pushPhase(ContestSessionPhase phase) => manager.pushPhase(phase);

  void dispose() {
    manager.dispose();
    service.endPlayback();
  }
}
