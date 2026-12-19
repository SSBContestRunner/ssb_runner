import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_run_spec.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/replay_answer_source.dart';
import 'package:ssb_runner/training/session_random.dart';

/// The answer sequence one run serves, together with the voices and the score
/// it is generated under.
class ContestAnswers {
  new({required this.spec, required this.deps, required this.callbacks});

  final ContestRunSpec spec;
  final ContestEngineDeps deps;
  final ContestRunCallbacks callbacks;

  /// Seed of the question and audio sequence of this run.
  late final SessionRandom random = SessionRandom(spec.seed);

  /// Per-round accent decisions shared by playback, pre-synthesis, cache keys
  /// and the QSO commit.
  late final AccentResolver accents = AccentResolver(
    policy: deps.accentPolicy,
    lookupDxccId: deps.dataManager.dxccManager.findCallsignDxccId,
  );

  late final ScoreManager scores = ScoreManager(
    contestId: spec.runId,
    stationCallsign: deps.dataManager.appSettings.stationCallsign,
    scoreCalculator: deps.contestType.scoreCalculator,
  );

  /// Question ordinal used by the `contest.match` diagnostics, starting at 1.
  int get questionIndex => _questionIndex;
  int _questionIndex = 0;

  /// The generated (or replayed) answers, with every served answer recorded.
  late final AnswerSource source = RecordingAnswerSource(
    callbacks.answers.answerSource ?? _generator(),
    (answer) {
      _questionIndex++;
      callbacks.answers.onAnswerGenerated?.call(answer);
    },
  );

  ContestAnswerGenerator _generator() => ContestAnswerGenerator(
    contestType: deps.contestType,
    callsignLoader: deps.dataManager.callsignLoader,
    profile: AnswerProfile(
      mode: spec.mode,
      difficulty: spec.difficulty,
      skipPolicy: callbacks.skipPolicy,
    ),
    random: random,
  );
}
