/// Type vocabulary of the run coordinator.
///
/// The coordinator drives many independent ports; this facade keeps its import
/// list readable instead of pinning one import per port type.
library;

export 'package:ssb_runner/audio/audio_player.dart' show AudioPlayer;
export 'package:ssb_runner/contest_run/key_event_handler.dart'
    show KeyEventHandler, OperationEvent;
export 'package:ssb_runner/contest_run/new/contest_answer_generator.dart'
    show AnswerSource, ContestAnswer;
export 'package:ssb_runner/contest_run/new/contest_data_manager.dart'
    show ContestAudioPorts, ContestDataManager, ContestStoragePorts;
export 'package:ssb_runner/contest_run/score_manager.dart' show ScoreManager;
export 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart'
    show AppLifecyclePhase, AppLifecyclePort;
export 'package:ssb_runner/training/training_profile.dart'
    show TrainingDifficulty, TrainingMode;
