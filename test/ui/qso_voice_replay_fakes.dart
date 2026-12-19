import 'dart:async';

import 'package:drift/drift.dart' hide isNull;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

/// Shared by every widget test in this suite so the process only ever holds
/// one database instance (drift warns about a second one).
final AppDatabase neverOpenedDatabase = AppDatabase(
  LazyDatabase(
    () async =>
        throw StateError('The replay widgets must not touch the database.'),
  ),
);

Future<AppSettings> createTestSettings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}

/// Replaces the global audio-ready probe the replay notifier consults before it
/// starts composing.
///
/// `false` mirrors a host whose audio engine is unusable, which is exactly what
/// the CI machines report.
void stubReplayAudioReady({required bool ready}) {
  resetAudioBootstrapForTesting();
  debugAudioBootstrapHooks = ready
      ? AudioBootstrapHooks(isInitialized: () => true)
      : const AudioBootstrapHooks(
          environment: <String, String>{'SSB_RUNNER_DISABLE_AUDIO': '1'},
        );
}

/// Restores the real audio probe. Call it from `tearDown`.
void resetReplayAudioStub() => resetAudioBootstrapForTesting();

ContestDataManager buildTestDataManager(
  AppSettings settings, {
  AppDatabase? database,
  AudioLoader? audioLoader,
  AudioPlayer? audioPlayer,
  ContestInputHandler? inputHandler,
}) {
  return ContestDataManager(
    audio: ContestAudioPorts(
      audioLoader: audioLoader ?? AudioLoader(),
      audioPlayer: audioPlayer ?? AudioPlayer(),
      appSettings: settings,
    ),
    storage: ContestStoragePorts(
      appDatabase: database ?? neverOpenedDatabase,
      callsignLoader: CallsignLoader(),
      dxccManager: DxccManager(database: database ?? neverOpenedDatabase),
    ),
    inputHandler: inputHandler ?? ContestInputHandler(),
  );
}

/// Minimal [ContestManager] the replay providers bind to: a controllable
/// session phase and a contest type that formats an exchange for the audio dump.
class ReplayTestManager extends ContestManager {
  new({
    required super.contestDataManager,
    ContestSessionPhase initialPhase = ContestSessionPhase.idle,
    bool initialRunning = false,
  }) : _phase = initialPhase,
       _running = initialRunning;

  final _phases = StreamController<ContestSessionPhase>.broadcast();
  final _runIds = StreamController<String>.broadcast();

  ContestSessionPhase _phase;
  bool _running;
  ContestType? _contestType;

  set contestType(ContestType? value) => _contestType = value;

  @override
  ContestType? get contestType => _contestType;

  @override
  ContestSessionPhase get sessionPhase => _phase;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  Stream<String> get contestRunIdStream => _runIds.stream;

  @override
  bool get isContestRunning => _running;

  void pushPhase(ContestSessionPhase phase) {
    _phase = phase;
    _running = phase != ContestSessionPhase.idle;
    _phases.add(phase);
  }

  void pushRunId(String runId) => _runIds.add(runId);

  @override
  void dispose() {
    unawaited(_phases.close());
    unawaited(_runIds.close());
  }
}

/// The audio loader the real `QsoVoiceReplayService` composes from.
///
/// Only the callsign piece carries audio ([callPcm]), so one recorded call is
/// the whole composition and an empty [callPcm] is an empty composition.
class FakeReplayAudioLoader extends AudioLoader {
  /// One recorded `loadCallsignWithDirs` call: the callsign first, the spoken
  /// exchange second.
  final List<({String accentDir, String text, List<String> dirs})>
  callsignLoads = <({String accentDir, String text, List<String> dirs})>[];

  List<int> callPcm = const <int>[1, 2, 3];

  @override
  Future<Uint8List> loadCallsignWithDirs(
    String accentDir,
    String callsign,
    List<String> dirs,
  ) async {
    callsignLoads.add((
      accentDir: accentDir,
      text: callsign,
      dirs: List<String>.unmodifiable(dirs),
    ));
    return callsignLoads.length.isOdd
        ? Uint8List.fromList(callPcm)
        : Uint8List(0);
  }

  @override
  Future<Uint8List> loadReplayRstAudio(String accentDir) async => Uint8List(0);
}

/// The shared player the replay service drives, with the transport observable.
class FakeReplayAudioPlayer extends AudioPlayer {
  new() : super();

  /// Every PCM buffer handed to the player, in order.
  final List<Uint8List> played = <Uint8List>[];

  /// `prepare()` installs the replay environment exactly once.
  int prepareCalls = 0;

  /// `interrupt()` drops the current queue.
  int interruptCalls = 0;

  /// `finish()` tears the replay environment down.
  int finishCalls = 0;

  bool _playing = false;
  Completer<void> _idle = Completer<void>();

  @override
  bool isPlaying() => _playing;

  @override
  Future<void> waitUntilIdle() => _idle.future;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {
    if (profile != null) {
      prepareCalls++;
    }
  }

  @override
  void preArmPreparedNoiseBed([PreparedNoiseBed? bed]) {}

  @override
  Future<void> startPlay() async {}

  @override
  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    AudioClipOptions clip = const AudioClipOptions(),
    int? loadMs,
  }) {
    played.add(pcmData);
    _playing = true;
    _idle = Completer<void>();
  }

  @override
  void resetStream() {
    interruptCalls++;
    _playing = false;
    _completeIdle();
  }

  @override
  void stopPlay() {
    finishCalls++;
    _playing = false;
    _completeIdle();
  }

  /// Simulates the player draining its queue.
  void endPlayback() {
    _playing = false;
    _completeIdle();
  }

  void _completeIdle() {
    if (!_idle.isCompleted) {
      _idle.complete();
    }
  }
}

/// Records what the notifier asks the replay service to do.
///
/// Override `qsoVoiceReplayServiceProvider` with it when a test needs the
/// composed request itself (for example the phonic-type fallback), which the
/// real service keeps private.
class FakeReplayService implements QsoVoiceReplayService {
  final List<QsoVoiceReplayRequest> requests = <QsoVoiceReplayRequest>[];
  int prepareCalls = 0;
  int interruptCalls = 0;
  int abandonCalls = 0;
  int finishCalls = 0;
  List<int> pcm = const <int>[1, 2, 3];

  bool _playing = false;
  Completer<void> _idle = Completer<void>();

  @override
  bool get isPlaying => _playing;

  @override
  Future<void> waitUntilIdle() => _idle.future;

  @override
  void preArmNoiseBed() {}

  @override
  Future<Uint8List> compose(QsoVoiceReplayRequest request) async {
    requests.add(request);
    return Uint8List.fromList(pcm);
  }

  @override
  void prepare() => prepareCalls++;

  @override
  void play(Uint8List pcm) {
    _playing = true;
    _idle = Completer<void>();
  }

  @override
  void interrupt() => interruptCalls++;

  @override
  void abandon() => abandonCalls++;

  @override
  void finish() {
    finishCalls++;
    endPlayback();
  }

  /// Simulates the player draining its queue.
  void endPlayback() {
    _playing = false;
    if (!_idle.isCompleted) _idle.complete();
  }
}

/// A contest type with no scoring behaviour: the replay only reads the spoken
/// form of the serial.
class FakeContestType implements ContestType {
  @override
  RegExp get allowExchangeRegex => RegExp('[A-Za-z0-9/]');

  @override
  ExchangeManager get exchangeManager => throw UnimplementedError();

  @override
  ScoreCalculator get scoreCalculator => throw UnimplementedError();

  @override
  String buildMyExchange(int qsoNumber) =>
      '59 ${qsoNumber.toString().padLeft(3, '0')}';

  @override
  String formatExchangeForAudio(String exchange) => 'zero zero $exchange';
}

/// One replayable correction: a wrong callsign with the full replay metadata.
QsoTableData replayableRecord({
  int id = 1,
  String callsign = 'K1ABD',
  String callsignCorrect = 'K1ABC',
  String exchange = '002',
  String exchangeCorrect = '002',
  int utcInSeconds = 10,
  String? accentDir = 'US',
  String? phonicType = 'standard',
}) {
  return QsoTableData(
    id: id,
    utcInSeconds: utcInSeconds,
    runId: 'run-1',
    stationCallsign: 'MYCALL',
    callsign: callsign,
    callsignCorrect: callsignCorrect,
    exchange: exchange,
    exchangeCorrect: exchangeCorrect,
    accentDir: accentDir,
    phonicType: phonicType,
    callPhonicDirs: accentDir == null ? null : 'ICAO,Number,ICAO,ICAO,ICAO',
    exchangePhonicDirs: accentDir == null ? null : 'Number,Number,Number',

    isMarked: false,
  );
}

/// Emits rows directly: the real provider only projects the database.
class FakeQsoRecordListNotifier extends QsoRecordListNotifier {
  new(this._rows);

  List<QsoResult> _rows;

  @override
  List<QsoResult> build() => _rows;

  void setRows(List<QsoResult> rows) {
    _rows = rows;
    state = rows;
  }
}

/// Owns the session phase from the test instead of from the manager stream.
class FakeSessionPhaseNotifier extends SessionPhaseNotifier {
  new(this._phase);

  ContestSessionPhase _phase;

  @override
  ContestSessionPhase build() => _phase;

  void setPhase(ContestSessionPhase phase) {
    _phase = phase;
    state = phase;
  }
}
