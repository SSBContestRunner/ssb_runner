import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';

/// Machine reasons a ticket precheck can fail.
enum RankedPrecheckFailure {
  unsupportedConfiguration,
  latencyVersionMismatch,
  invalidTicket,
  generationFailed,
  maxScoreMismatch,
  packHashMismatch,
}

/// Outcome of the local package precheck.
class RankedPrecheckResult {
  const new({this.pack, this.failure, this.detail});

  final RankedPack? pack;
  final RankedPrecheckFailure? failure;
  final String? detail;

  bool get isSuccess => pack != null;
}

/// Rebuilds the ticket's full pack locally and compares every bound field.
///
/// The precheck is a local self-check only: the server never trusts it. A
/// failure must prevent `start` and lead to an explicit `abandon` with the
/// machine `precheckReason` derived from [RankedPrecheckFailure].
class RankedPrecheck {
  const new({required this.pool, required this.latency});

  final List<PoolEntry> pool;
  final ContentLatencyManifest latency;

  RankedPrecheckResult check(RankedTicket ticket) {
    final shape = _shapeFailure(ticket);
    if (shape != null) return shape;
    final configFailure = _configFailure(ticket);
    if (configFailure != null) return configFailure;
    final pack = _generate(ticket);
    if (pack is RankedPrecheckResult) return pack;
    return _compare(ticket, pack as RankedPack);
  }

  RankedPrecheckResult? _shapeFailure(RankedTicket ticket) =>
      _shapeIsValid(ticket) ? null : _shapeFailureResult;

  bool _shapeIsValid(RankedTicket ticket) =>
      _hasShapeCodes(ticket) && _hasShapeSizes(ticket);

  bool _hasShapeCodes(RankedTicket ticket) =>
      _hex32.hasMatch(ticket.variantNonce) && _hex64.hasMatch(ticket.packHash);

  bool _hasShapeSizes(RankedTicket ticket) =>
      ticket.packLength > 0 &&
      ticket.packLength % 4 == 0 &&
      isContinentCode(ticket.stationContinent) &&
      ticket.maxScore > 0;

  RankedPrecheckResult? _configFailure(RankedTicket ticket) {
    if (!_panelMatches(ticket)) return _unsupportedResult;
    if (!_graceMatches(ticket)) return _unsupportedResult;
    if (!_versionsMatch(ticket)) return _unsupportedResult;
    if (latency.contentVersion != ticket.contentVersion) {
      return const RankedPrecheckResult(
        failure: RankedPrecheckFailure.latencyVersionMismatch,
        detail: 'content_latency_version',
      );
    }
    return null;
  }

  bool _panelMatches(RankedTicket ticket) =>
      ticket.contestId == kContestId &&
      ticket.modeId == kModeId &&
      ticket.difficultyId == kDifficultyId &&
      ticket.durationSeconds == kDurationSeconds;

  bool _graceMatches(RankedTicket ticket) =>
      ticket.accentId == 'auto' &&
      ticket.startGraceSeconds == kStartGraceMs ~/ 1000 &&
      ticket.submitGraceSeconds == kSubmitGraceMs ~/ 1000;

  bool _versionsMatch(RankedTicket ticket) =>
      ticket.rulesetVersion == kRulesetVersion &&
      ticket.generatorVersion == kGeneratorVersion &&
      ticket.contentVersion == kContentVersion &&
      ticket.seedPoolVersion == kSeedPoolVersion;

  Object _generate(RankedTicket ticket) {
    try {
      return generateRankedPack(
        pool: pool,
        latencyResolver: contentLatencyResolver(latency),
        questionSeed: ticket.questionSeed,
        stationContinent: ticket.stationContinent,
        variantNonce: ticket.variantNonce,
        versions: PackVersions(
          contestId: ticket.contestId,
          modeId: ticket.modeId,
          difficultyId: ticket.difficultyId,
          durationSeconds: ticket.durationSeconds,
          rulesetVersion: ticket.rulesetVersion,
          contentVersion: ticket.contentVersion,
          generatorVersion: ticket.generatorVersion,
          seedPoolVersion: ticket.seedPoolVersion,
        ),
        packLength: ticket.packLength,
      );
    } on LeaderboardGenerationException catch (error) {
      return RankedPrecheckResult(
        failure: RankedPrecheckFailure.generationFailed,
        detail: error.code,
      );
    }
  }

  RankedPrecheckResult _compare(RankedTicket ticket, RankedPack pack) {
    if (pack.maxScore != ticket.maxScore) {
      return const RankedPrecheckResult(
        failure: RankedPrecheckFailure.maxScoreMismatch,
        detail: 'maxScore',
      );
    }
    if (pack.packHash != ticket.packHash) {
      return const RankedPrecheckResult(
        failure: RankedPrecheckFailure.packHashMismatch,
        detail: 'packHash',
      );
    }
    return RankedPrecheckResult(pack: pack);
  }
}

final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');
final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

const RankedPrecheckResult _shapeFailureResult = RankedPrecheckResult(
  failure: RankedPrecheckFailure.invalidTicket,
  detail: 'ticket_shape',
);

const RankedPrecheckResult _unsupportedResult = RankedPrecheckResult(
  failure: RankedPrecheckFailure.unsupportedConfiguration,
  detail: 'ticket_configuration',
);
