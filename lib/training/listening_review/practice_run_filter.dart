import 'package:flutter/foundation.dart' show immutable;

/// Local calendar month used by the history month filter.
@immutable
class PracticeRunMonth {
  const new(this.year, this.month);

  final int year;
  final int month;

  /// UTC half-open range covering this local month.
  ({int startMs, int endMs}) utcRange() {
    final start = DateTime(year, month).toUtc();
    final end = DateTime(year, month + 1).toUtc();
    return (
      startMs: start.millisecondsSinceEpoch,
      endMs: end.millisecondsSinceEpoch,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PracticeRunMonth && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  String toString() => '$year-${month.toString().padLeft(2, '0')}';
}

/// Contest/mode/difficulty selection shared by history and detail navigation.
@immutable
class PracticeRunCriteria {
  const new({this.contestId, this.modeId, this.difficultyId});

  final String? contestId;
  final String? modeId;
  final String? difficultyId;

  bool get isEmpty =>
      contestId == null && modeId == null && difficultyId == null;

  @override
  bool operator ==(Object other) =>
      other is PracticeRunCriteria &&
      other.contestId == contestId &&
      other.modeId == modeId &&
      other.difficultyId == difficultyId;

  @override
  int get hashCode => Object.hash(contestId, modeId, difficultyId);
}

/// Filter applied to the catalogue list and adjacent-run navigation.
@immutable
class PracticeRunFilter {
  const new({
    this.month,
    this.criteria = const PracticeRunCriteria(),
    this.markedOnly = false,
  });

  static const all = PracticeRunFilter();

  final PracticeRunMonth? month;
  final PracticeRunCriteria criteria;
  final bool markedOnly;

  String? get contestId => criteria.contestId;
  String? get modeId => criteria.modeId;
  String? get difficultyId => criteria.difficultyId;
  bool get isEmpty => month == null && criteria.isEmpty && !markedOnly;

  PracticeRunFilter copyWith({
    PracticeRunMonth? month,
    PracticeRunCriteria? criteria,
    bool? markedOnly,
    bool clearMonth = false,
  }) => PracticeRunFilter(
    month: clearMonth ? null : (month ?? this.month),
    criteria: criteria ?? this.criteria,
    markedOnly: markedOnly ?? this.markedOnly,
  );

  @override
  bool operator ==(Object other) =>
      other is PracticeRunFilter &&
      other.month == month &&
      other.criteria == criteria &&
      other.markedOnly == markedOnly;

  @override
  int get hashCode => Object.hash(month, criteria, markedOnly);
}

/// Stable cursor after the last row of a catalogue page.
class PracticeRunCursor {
  const new({required this.startedAtUtc, required this.runId});

  final int? startedAtUtc;
  final String runId;
}
