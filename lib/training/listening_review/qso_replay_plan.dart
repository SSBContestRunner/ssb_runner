import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

/// Why a replay segment is not available.
enum ReplayUnavailableReason {
  missingMetadata,
  missingPhonicDirs,
  phonicMismatch,
  missingExchangeText,
  unknownContest,
}

/// Per-content availability of one QSO row's synthesized voice.
class QsoReplayAvailability {
  const new({
    required this.callAvailable,
    required this.exchangeAvailable,
    this.callReason,
    this.exchangeReason,
  });

  final bool callAvailable;
  final bool exchangeAvailable;
  final ReplayUnavailableReason? callReason;
  final ReplayUnavailableReason? exchangeReason;

  bool availableFor(ReplayContent content) => switch (content) {
    ReplayContent.callOnly => callAvailable,
    ReplayContent.exchangeOnly => exchangeAvailable,
    ReplayContent.both => callAvailable && exchangeAvailable,
  };

  ReplayUnavailableReason? reasonFor(ReplayContent content) =>
      switch (content) {
        ReplayContent.callOnly => callReason,
        ReplayContent.exchangeOnly => exchangeReason,
        ReplayContent.both =>
          callReason ??
              (callAvailable
                  ? exchangeReason
                  : ReplayUnavailableReason.missingMetadata),
      };
}

const Set<String> _validPhonicDirs = {
  'ICAO',
  'Number',
  'Alphabet',
  'Location',
  'Common',
};

bool _dirsMatch(String text, List<String>? dirs) {
  if (text.isEmpty || dirs == null || dirs.length != text.runes.length) {
    return false;
  }
  for (var index = 0; index < dirs.length; index++) {
    if (!_validPhonicDirs.contains(dirs[index])) return false;
  }
  return true;
}

String? _spokenExchange(QsoResult row, String? contestId) {
  final stored = row.exchangeReadText;
  if (stored != null && stored.isNotEmpty) return stored;
  if (contestId == null) return null;
  final definition = ContestRegistry.byIdOrNull(
    ContestRegistry.canonicalId(contestId),
  );
  if (definition == null) return null;
  final spoken = definition.formatReceivedExchangeForAudio(row.correctExchange);
  return spoken.isEmpty ? null : spoken;
}

/// Computes what can be synthesized for [row] without the current contest.
QsoReplayAvailability qsoReplayAvailability(
  QsoResult row, {
  String? contestId,
}) {
  final accent = row.accentDir;
  final callReason = _callReason(row, accent);
  final exchangeReason = _exchangeReason(row, accent, contestId);
  return QsoReplayAvailability(
    callAvailable: callReason == null,
    exchangeAvailable: exchangeReason == null,
    callReason: callReason,
    exchangeReason: exchangeReason,
  );
}

ReplayUnavailableReason? _callReason(QsoResult row, String? accent) {
  if (accent == null || accent.isEmpty) {
    return ReplayUnavailableReason.missingMetadata;
  }
  if (row.correctCall.trim().isEmpty) {
    return ReplayUnavailableReason.missingMetadata;
  }
  if (row.callPhonicDirs == null) {
    return ReplayUnavailableReason.missingPhonicDirs;
  }
  return _dirsMatch(row.correctCall, row.callPhonicDirs)
      ? null
      : ReplayUnavailableReason.phonicMismatch;
}

ReplayUnavailableReason? _exchangeReason(
  QsoResult row,
  String? accent,
  String? contestId,
) {
  if (accent == null || accent.isEmpty) {
    return ReplayUnavailableReason.missingMetadata;
  }
  final spoken = _spokenExchange(row, contestId);
  if (spoken == null) {
    return row.exchangeReadText == null &&
            (contestId == null ||
                ContestRegistry.canonicalId(contestId) == null)
        ? ReplayUnavailableReason.unknownContest
        : ReplayUnavailableReason.missingExchangeText;
  }
  if (row.exchangePhonicDirs == null) {
    return ReplayUnavailableReason.missingPhonicDirs;
  }
  return _dirsMatch(spoken, row.exchangePhonicDirs)
      ? null
      : ReplayUnavailableReason.phonicMismatch;
}
