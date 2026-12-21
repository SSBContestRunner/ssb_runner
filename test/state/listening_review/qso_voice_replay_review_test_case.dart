import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../../ui/qso_voice_replay_fakes.dart';

class _ThrowingReplayService extends FakeReplayService {
  @override
  Future<Uint8List> compose(QsoVoiceReplayRequest request) async =>
      throw StateError('boom');
}

QsoVoiceReplayTarget _target({
  int id = 1,
  String call = 'K1ABC',
  ReplayContent content = ReplayContent.both,
  String? contestId,
  bool blind = false,
  String? exchangeReadText,
}) {
  final row = qsoResultsFromRecords([
    replayableRecord(id: id, callsignCorrect: call),
  ]).single.copyWithReview(exchangeReadText: exchangeReadText);
  return QsoVoiceReplayTarget(
    key: QsoVoiceReplayKey(
      runId: 'run-1',
      qsoId: id,
      content: content,
      call: call,
    ),
    row: row,
    contestId: contestId,
    blind: blind,
  );
}

Future<void> _waitUntil(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<ProviderContainer> _open({QsoVoiceReplayService? service}) async {
  final settings = await createTestSettings();
  final manager = ReplayTestManager(
    contestDataManager: buildTestDataManager(settings),
  )..contestType = FakeContestType();
  addTearDown(manager.dispose);
  final container = createTestContainer(
    overrides: [
      contestManagerProvider.overrideWithValue(manager),
      sessionPhaseProvider.overrideWith(
        () => FakeSessionPhaseNotifier(ContestSessionPhase.idle),
      ),
      if (service != null)
        qsoVoiceReplayServiceProvider.overrideWithValue(service),
    ],
  )..read(sessionPhaseProvider);
  addTearDown(container.dispose);
  return container;
}

QsoVoiceReplayState _state(ProviderContainer container) =>
    container.read(qsoVoiceReplayProvider);

QsoVoiceReplayNotifier _notifier(ProviderContainer container) =>
    container.read(qsoVoiceReplayProvider.notifier);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    stubReplayAudioReady(ready: true);
  });

  tearDown(resetReplayAudioStub);

  test('playReview starts the requested content', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);
    final target = _target(content: ReplayContent.callOnly, blind: true);

    _notifier(container).playReview(target);

    expect(_state(container).key, target.key);
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');
    expect(service.requests.single.call.text, 'K1ABC');
    expect(service.requests.single.exchange.text, isEmpty);
    expect(_state(container).playback.blind, isTrue);
  });

  test('playing the same key again stops the clip', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);
    final target = _target();

    _notifier(container).playReview(target);
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');
    _notifier(container).playReview(target);

    expect(_state(container).playingId, isNull);
    expect(_state(container).notice?.kind, QsoVoiceReplayNoticeKind.stopped);
  });

  test(
    'restart replays the current target without an interrupt notice',
    () async {
      final service = FakeReplayService();
      final container = await _open(service: service);
      final target = _target();

      _notifier(container).playReview(target);
      await _waitUntil(
        () => service.requests.isNotEmpty,
        reason: 'composition',
      );
      _notifier(container).restart();

      expect(_state(container).key, target.key);
      expect(_state(container).notice, isNull);
      await _waitUntil(
        () => service.requests.length == 2,
        reason: 'the restarted composition',
      );
    },
  );

  test('restart without a target does nothing', () async {
    final container = await _open(service: FakeReplayService());

    _notifier(container).restart();

    expect(_state(container).playingId, isNull);
  });

  test('a forced restart replaces the running clip silently', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);

    _notifier(container).playReview(_target());
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');
    _notifier(container)
        .playReview(_target(id: 2, call: 'K2DEF'), forceRestart: true);

    expect(_state(container).notice, isNull);
    expect(_state(container).key?.qsoId, 2);
  });

  test('a failing composition reports the failure', () async {
    final container = await _open(service: _ThrowingReplayService());

    _notifier(container).playReview(_target());
    await _waitUntil(
      () => _state(container).failure != null,
      reason: 'the compose failure',
    );

    expect(_state(container).failure, QsoVoiceReplayFailure.composeFailed);
    expect(_state(container).notice?.kind, QsoVoiceReplayNoticeKind.failed);
  });

  test('the stored exchange text is replayed verbatim', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);

    _notifier(container).playReview(
      _target(content: ReplayContent.exchangeOnly, exchangeReadText: '0042'),
    );
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');

    expect(service.requests.single.exchange.text, '0042');
  });

  test('a known contest formats the exchange when nothing is stored', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);

    _notifier(container).playReview(
      _target(content: ReplayContent.exchangeOnly, contestId: 'CQ-WPX'),
    );
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');

    expect(service.requests.single.exchange.text, '002');
  });

  test('stopIfOwnedBy leaves a replay of another run alone', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);
    final target = _target();

    _notifier(container).playReview(target);
    await _waitUntil(() => service.requests.isNotEmpty, reason: 'composition');
    _notifier(container).stopIfOwnedBy('run-2');

    expect(_state(container).key, target.key);

    _notifier(container).stopIfOwnedBy('run-1');

    expect(_state(container).playingId, isNull);
    expect(_state(container).notice?.kind, QsoVoiceReplayNoticeKind.stopped);
  });

  test('stopIfOwnedBy survives a disposed container', () async {
    final service = FakeReplayService();
    final container = await _open(service: service);
    final notifier = _notifier(container)..playReview(_target());

    container.dispose();

    expect(() => notifier.stopIfOwnedBy('run-1'), returnsNormally);
  });
}
