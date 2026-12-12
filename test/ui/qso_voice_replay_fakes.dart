import 'dart:async';

import 'package:drift/drift.dart' hide isNull;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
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
import 'package:ssb_runner/settings/app_settings.dart';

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

ContestDataManager buildTestDataManager(
  AppSettings settings, {
  AppDatabase? database,
}) {
  return ContestDataManager(
    audioLoader: AudioLoader(),
    audioPlayer: AudioPlayer(),
    appSettings: settings,
    appDatabase: database ?? neverOpenedDatabase,
    callsignLoader: CallsignLoader(),
    dxccManager: DxccManager(database: database ?? neverOpenedDatabase),
    inputHandler: ContestInputHandler(),
  );
}

/// Minimal [ContestManager] the replay cubit binds to: a controllable session
/// phase and a contest type that formats an exchange for the audio dump.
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

  void dispose() {
    unawaited(_phases.close());
    unawaited(_runIds.close());
  }
}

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
  );
}
