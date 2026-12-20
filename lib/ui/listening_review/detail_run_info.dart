import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

class DetailRunInfo extends StatelessWidget {
  const new({super.key, required this.entry, required this.counts});

  final PracticeRunEntry entry;
  final PracticeRunCounts counts;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final summary = entry.summary;
    final corrections = counts.errorRecordCount;
    final accuracyText = '${(counts.accuracy * 100).toStringAsFixed(1)}%';
    final hasDuplicates = counts.duplicateRecordCount > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_contestName(l10n, summary)} · '
            '${_modeName(l10n, summary)} · '
            '${_difficultyName(l10n, summary)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                hasDuplicates
                    ? l10n.detailQsoWithDuplicates(
                        counts.effectiveQsoCount,
                        counts.totalRecordCount,
                      )
                    : l10n.detailQsoCount(counts.effectiveQsoCount),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              Text(
                '${l10n.historyColumnAccuracy} $accuracyText',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              if (corrections > 0)
                Text(
                  l10n.detailCorrections(corrections),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
            ],
          ),
          if (summary.setup.source != PracticeRunSource.review)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.detailLegacySummary,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.tertiary),
              ),
            ),
        ],
      ),
    );
  }

  String _contestName(AppLocalizations l10n, PracticeRunSummary s) {
    final id = s.setup.contest.contestId;
    if (id == null) return l10n.historyUnknownContest;
    return s.contestName.isEmpty ? id : s.contestName;
  }

  String _modeName(AppLocalizations l10n, PracticeRunSummary s) {
    final id = s.setup.modeId;
    if (id == null) return l10n.historyUnknownValue;
    return switch (id) {
      'run' ||
      'search-and-pounce' ||
      'pileup' => l10n.trainingModeLabelById(id),
      _ => l10n.historyUnknownValue,
    };
  }

  String _difficultyName(AppLocalizations l10n, PracticeRunSummary s) {
    final id = s.setup.difficultyId;
    if (id == null) return l10n.historyUnknownValue;
    final snapshot = id == 'custom' ? _snapshotFromReview() : null;
    return switch (id) {
      'beginner' ||
      'standard' ||
      'advanced' ||
      'custom' => l10n.difficultyNameById(id, snapshot: snapshot),
      _ => l10n.historyUnknownValue,
    };
  }

  DifficultySnapshot? _snapshotFromReview() {
    final json = entry.reviewJson;
    if (json == null) return null;
    try {
      return TrainingRunReview.decode(json).metadata.difficultySnapshot;
    } on Object {
      return null;
    }
  }
}
