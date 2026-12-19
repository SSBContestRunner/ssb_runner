import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';

/// Local verified-score preview of a ranked draft.
///
/// It uses the same [settleVerified] function as the service so the UI can
/// warn when the server result differs ("recomputed with the ranked rules").
class RankedVerifiedPreview {
  const new({required this.settlement});

  factory fromJournal({
    required RankedPack pack,
    required RankedDraftJournal journal,
  }) => RankedVerifiedPreview(
    settlement: settleVerified(
      pack: pack,
      stationContinent: pack.stationContinent,
      served: [
        for (final event in journal.served)
          ServedEvent(ordinal: event.ordinal, atMs: event.atMs),
      ],
      answers: [
        for (final event in journal.answers)
          AnswerEvent(
            ordinal: event.ordinal,
            atMs: event.atMs,
            callsign: event.callsign,
            exchange: event.exchange,
          ),
      ],
    ),
  );

  final SettlementResult settlement;

  int get verifiedScore => settlement.verifiedScore;
  int get verifiedQsoCount => settlement.verifiedQsoCount;
  double get normalizedScore => settlement.normalizedScore;
  int get maxScoreForServed => settlement.maxScoreForServed;
  bool get hasIntegrityFailure => settlement.hasIntegrityFailure;
}
