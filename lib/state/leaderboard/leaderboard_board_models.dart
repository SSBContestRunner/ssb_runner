import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';

/// Public board windows exposed by the UI.
enum LeaderboardWindow { all, week, month }

/// The eight board dimensions that form `boardKey`.
class LeaderboardDimensions {
  new _(Map<String, Object?> json)
    : contestId = _text(json, 'contestId'),
      modeId = _text(json, 'modeId'),
      difficultyId = _text(json, 'difficultyId'),
      durationBucket = _text(json, 'durationBucket'),
      rulesetVersion = LeaderboardJson.integer(
        json['rulesetVersion'],
        'rulesetVersion',
      ),
      contentVersion = _text(json, 'contentVersion'),
      generatorVersion = LeaderboardJson.integer(
        json['generatorVersion'],
        'generatorVersion',
      ),
      seedPoolVersion = LeaderboardJson.integer(
        json['seedPoolVersion'],
        'seedPoolVersion',
      );

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _dimensionKeys, 'dimensions');
    return LeaderboardDimensions._(json);
  }

  final String contestId;
  final String modeId;
  final String difficultyId;
  final String durationBucket;
  final int rulesetVersion;
  final String contentVersion;
  final int generatorVersion;
  final int seedPoolVersion;

  Map<String, String> toQueryParameters() => <String, String>{
    'contestId': contestId,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'durationBucket': durationBucket,
    'rulesetVersion': '$rulesetVersion',
    'contentVersion': contentVersion,
    'generatorVersion': '$generatorVersion',
    'seedPoolVersion': '$seedPoolVersion',
  };
}

/// Board dimensions of Protocol v1 (`CQ-WPX / run / standard / 1800s`).
LeaderboardDimensions defaultLeaderboardDimensions() =>
    LeaderboardDimensions.fromJson(<String, Object?>{
      'contestId': kContestId,
      'modeId': kModeId,
      'difficultyId': kDifficultyId,
      'durationBucket': '${kDurationSeconds}s',
      'rulesetVersion': kRulesetVersion,
      'contentVersion': kContentVersion,
      'generatorVersion': kGeneratorVersion,
      'seedPoolVersion': kSeedPoolVersion,
    });

String _text(Map<String, Object?> json, String key) =>
    LeaderboardJson.nonEmptyString(json[key], key);

/// One leaderboard page request.
///
/// [windowKey] is the concrete server window key (`all`, `week:YYYY-Www`
/// or `month:YYYY-MM`); the board controller resolves the current UTC key.
class LeaderboardBoardQuery {
  const new({
    required this.dimensions,
    required this.windowKey,
    this.limit = 50,
    this.cursor,
  });

  final LeaderboardDimensions dimensions;
  final String windowKey;
  final int limit;
  final String? cursor;
}

/// One public leaderboard row (never contains a `playerId`).
class LeaderboardEntry {
  new _(Map<String, Object?> json)
    : rank = LeaderboardJson.integer(json['rank'], 'rank'),
      publicId = LeaderboardJson.nonEmptyString(json['publicId'], 'publicId'),
      displayName = LeaderboardJson.optionalText(json, 'displayName'),
      callsign = LeaderboardJson.optionalText(json, 'callsign'),
      callsignVerified = LeaderboardJson.boolean(
        json['callsignVerified'],
        'callsignVerified',
      ),
      continent = LeaderboardJson.optionalText(json, 'continent'),
      runCount = LeaderboardJson.integer(json['runCount'], 'runCount'),
      boardTotal = LeaderboardJson.integer(json['boardTotal'], 'boardTotal'),
      boardScore = LeaderboardJson.number(json['boardScore'], 'boardScore'),
      bestQso = LeaderboardJson.optionalInt(json, 'bestQso'),
      bestRate = LeaderboardJson.optionalNumber(json, 'bestRate'),
      bestEndedAt = LeaderboardJson.optionalInt(json, 'bestEndedAt');

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _entryKeys, 'leaderboard entry');
    return LeaderboardEntry._(json);
  }

  final int rank;
  final String publicId;
  final String? displayName;
  final String? callsign;
  final bool callsignVerified;
  final String? continent;
  final int runCount;
  final int boardTotal;
  final double boardScore;
  final int? bestQso;
  final double? bestRate;
  final int? bestEndedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'rank': rank,
    'publicId': publicId,
    'displayName': displayName,
    'callsign': callsign,
    'callsignVerified': callsignVerified,
    'continent': continent,
    'runCount': runCount,
    'boardTotal': boardTotal,
    'boardScore': boardScore,
    'bestQso': bestQso,
    'bestRate': bestRate,
    'bestEndedAt': bestEndedAt,
  };
}

/// One public leaderboard page (`GET /leaderboards`).
class LeaderboardPage {
  new _(Map<String, Object?> json)
    : boardKey = LeaderboardJson.nonEmptyString(json['boardKey'], 'boardKey'),
      windowKey = LeaderboardJson.nonEmptyString(
        json['windowKey'],
        'windowKey',
      ),
      total = LeaderboardJson.integer(json['total'], 'total'),
      nextCursor = LeaderboardJson.optionalText(json, 'nextCursor'),
      entries = _entries(json['entries']);

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _pageKeys, 'leaderboard page');
    return LeaderboardPage._(json);
  }

  final String boardKey;
  final String windowKey;
  final int total;
  final String? nextCursor;
  final List<LeaderboardEntry> entries;

  /// Returns a page that appends [next] entries and keeps its cursor/total.
  LeaderboardPage withMore(LeaderboardPage next) =>
      LeaderboardPage._(<String, Object?>{
        'boardKey': boardKey,
        'windowKey': windowKey,
        'total': next.total,
        'nextCursor': next.nextCursor,
        'entries': <Object?>[
          for (final entry in entries) entry.toJson(),
          for (final entry in next.entries) entry.toJson(),
        ],
      });
}

/// The caller's own rank and best-three totals (`GET /leaderboards/mine`).
class LeaderboardMine {
  new _(Map<String, Object?> json)
    : boardKey = LeaderboardJson.nonEmptyString(json['boardKey'], 'boardKey'),
      windowKey = LeaderboardJson.nonEmptyString(
        json['windowKey'],
        'windowKey',
      ),
      ranked = LeaderboardJson.boolean(json['ranked'], 'ranked'),
      rank = LeaderboardJson.optionalInt(json, 'rank'),
      total = LeaderboardJson.integer(json['total'], 'total'),
      runCount = LeaderboardJson.integer(json['runCount'], 'runCount'),
      boardTotal = LeaderboardJson.integer(json['boardTotal'], 'boardTotal'),
      boardScore = LeaderboardJson.optionalNumber(json, 'boardScore'),
      bestQso = LeaderboardJson.optionalInt(json, 'bestQso'),
      bestRate = LeaderboardJson.optionalNumber(json, 'bestRate'),
      bestEndedAt = LeaderboardJson.optionalInt(json, 'bestEndedAt');

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _mineKeys, 'my leaderboard');
    return LeaderboardMine._(json);
  }

  final String boardKey;
  final String windowKey;
  final bool ranked;
  final int? rank;
  final int total;
  final int runCount;
  final int boardTotal;
  final double? boardScore;
  final int? bestQso;
  final double? bestRate;
  final int? bestEndedAt;
}

List<LeaderboardEntry> _entries(Object? value) {
  final items = LeaderboardJson.list(value, 'entries');
  return <LeaderboardEntry>[
    for (final item in items)
      LeaderboardEntry.fromJson(LeaderboardJson.map(item, 'entry')),
  ];
}

const Set<String> _entryKeys = {
  'rank',
  'publicId',
  'displayName',
  'callsign',
  'callsignVerified',
  'continent',
  'runCount',
  'boardTotal',
  'boardScore',
  'bestQso',
  'bestRate',
  'bestEndedAt',
};

const Set<String> _pageKeys = {
  'boardKey',
  'windowKey',
  'total',
  'nextCursor',
  'entries',
};

const Set<String> _mineKeys = {
  'boardKey',
  'windowKey',
  'ranked',
  'rank',
  'total',
  'runCount',
  'boardTotal',
  'boardScore',
  'bestQso',
  'bestRate',
  'bestEndedAt',
};

const Set<String> _dimensionKeys = {
  'contestId',
  'modeId',
  'difficultyId',
  'durationBucket',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
};
