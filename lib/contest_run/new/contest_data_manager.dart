import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// The audio ports one run drives.
class ContestAudioPorts {
  const new({
    required this.audioLoader,
    required this.audioPlayer,
    required this.appSettings,
  });

  final AudioLoader audioLoader;
  final AudioPlayer audioPlayer;
  final AppSettings appSettings;
}

/// The persistence and lookup ports one run drives.
class ContestStoragePorts {
  const new({
    required this.appDatabase,
    required this.callsignLoader,
    required this.dxccManager,
  });

  final AppDatabase appDatabase;
  final CallsignLoader callsignLoader;
  final DxccManager dxccManager;
}

class ContestDataManager {
  const new({
    required this.audio,
    required this.storage,
    required this.inputHandler,
  });

  final ContestAudioPorts audio;
  final ContestStoragePorts storage;
  final ContestInputHandler inputHandler;

  AudioLoader get audioLoader => audio.audioLoader;
  AudioPlayer get audioPlayer => audio.audioPlayer;
  AppSettings get appSettings => audio.appSettings;
  AppDatabase get appDatabase => storage.appDatabase;
  CallsignLoader get callsignLoader => storage.callsignLoader;
  DxccManager get dxccManager => storage.dxccManager;
}
