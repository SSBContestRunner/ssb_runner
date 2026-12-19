import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_question_marks.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';

/// Who the operator is operating: the run id, its data ports and the rules.
class ContestOperationContext {
  const new({
    required this.runId,
    required this.dataManager,
    required this.contestType,
    this.marks,
  });

  final String runId;
  final ContestDataManager dataManager;
  final ContestType contestType;
  final ContestQuestionMarks? marks;
}
