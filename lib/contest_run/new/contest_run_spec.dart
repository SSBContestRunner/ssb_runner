import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_question_marks.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Identity of one run: what to log under and how it was launched.
class ContestRunSpec {
  const new({
    required this.runId,
    required this.mode,
    required this.difficulty,
    required this.seeds,
  });

  final String runId;
  final TrainingMode mode;

  /// Resolved difficulty frozen for this run (official or custom).
  final ResolvedDifficulty difficulty;
  final TrainingSeeds seeds;

  int get seed => seeds.questionSeed;
  int get audioSeed => seeds.audioSeed;
}

/// Collaborators the run drives.
class ContestEngineDeps {
  const new({
    required this.contestType,
    required this.contestTimer,
    required this.dataManager,
    required this.accentPolicy,
  });

  final ContestType contestType;
  final ContestTimer contestTimer;
  final ContestDataManager dataManager;
  final AccentPolicy accentPolicy;
}

/// Hooks the coordinator provides to observe the generated answers.
class ContestRunAnswerCallbacks {
  const new({
    this.answerSource,
    this.onAnswerGenerated,
    this.onAnswersExhausted,
  });

  final AnswerSource? answerSource;
  final void Function(ContestAnswer answer)? onAnswerGenerated;
  final void Function(String reason)? onAnswersExhausted;
}

/// Hooks the coordinator provides to observe generated answers and marks.
class ContestRunCallbacks {
  const new({
    this.answers = const ContestRunAnswerCallbacks(),
    this.skipPolicy = SkipPolicy.requeue,
    this.marks,
  });

  final ContestRunAnswerCallbacks answers;
  final SkipPolicy skipPolicy;
  final ContestQuestionMarks? marks;
}
