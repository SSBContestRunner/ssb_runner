import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/quality.dart';
import 'package:ssb_leaderboard_packs/src/simulation.dart';

/// Fixed, traceable inputs that lock one batch.
class BatchInputs {
  const new({
    required this.sdkVersion,
    required this.contentVersion,
    required this.contentLatencyManifestSha256,
    required this.generatorVersion,
    required this.rulesetVersion,
    required this.seedPoolVersion,
    required this.poolEpoch,
    required this.packLength,
    required this.targetCountsPerContinent,
    required this.maxCandidatesPerContinent,
    required this.qualityBandwidthVersion,
    required this.simulationModelVersion,
    required this.manifestVersion,
    required this.manifestIssuedAt,
    required this.manifestExpiresAt,
    required this.manifestMinVersion,
    this.historyPoolStats,
    this.qualityBaselineOverride,
    this.historyPackHashes = const <String>[],
    this.requireAllContinents = true,
    this.enforceDurationCoverage = true,
  });

  final String sdkVersion;
  final String contentVersion;
  final String contentLatencyManifestSha256;
  final int generatorVersion;
  final int rulesetVersion;
  final int seedPoolVersion;
  final int poolEpoch;
  final int packLength;
  final Map<String, int> targetCountsPerContinent;
  final int maxCandidatesPerContinent;
  final int qualityBandwidthVersion;
  final String simulationModelVersion;
  final int manifestVersion;
  final int manifestIssuedAt;
  final int manifestExpiresAt;
  final int manifestMinVersion;

  /// Optional historical pool statistics merged into the global baseline.
  final HistoryPoolStats? historyPoolStats;

  /// Optional explicit baseline (used by fixtures and audits).
  final QualityBaseline? qualityBaselineOverride;
  final List<String> historyPackHashes;
  final bool requireAllContinents;
  final bool enforceDurationCoverage;

  Map<String, Object?> toJson() => <String, Object?>{
    'sdkVersion': sdkVersion,
    'contentVersion': contentVersion,
    'contentLatencyManifestSha256': contentLatencyManifestSha256,
    'generatorVersion': generatorVersion,
    'rulesetVersion': rulesetVersion,
    'seedPoolVersion': seedPoolVersion,
    'poolEpoch': poolEpoch,
    'packLength': packLength,
    'targetCountsPerContinent': <String, Object?>{
      for (final continent in kContinentCodes)
        continent: targetCountsPerContinent[continent] ?? 0,
    },
    'maxCandidatesPerContinent': maxCandidatesPerContinent,
    'qualityBandwidthVersion': qualityBandwidthVersion,
    'simulationModelVersion': simulationModelVersion,
    'manifestVersion': manifestVersion,
    'manifestIssuedAt': manifestIssuedAt,
    'manifestExpiresAt': manifestExpiresAt,
    'manifestMinVersion': manifestMinVersion,
    'requireAllContinents': requireAllContinents,
    'enforceDurationCoverage': enforceDurationCoverage,
    'historyBaseline': historyPoolStats?.toJson(),
    'qualityBaselineOverride': qualityBaselineOverride?.toJson(),
    'historyPackHashCount': historyPackHashes.length,
  };
}

/// One accepted pack candidate with its measured quality vector.
class AcceptedVariant {
  const new({
    required this.candidateIndex,
    required this.seed,
    required this.variantNonce,
    required this.pack,
    required this.quality,
  });

  final int candidateIndex;
  final String seed;
  final String variantNonce;
  final RankedPack pack;
  final QualityVector quality;

  String get stationContinent => pack.stationContinent;
  String get packHash => pack.packHash;

  Map<String, Object?> toJson() => <String, Object?>{
    'candidateIndex': candidateIndex,
    'seed': seed,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
    'packHash': packHash,
    'objectKey': pack.objectKey,
    'packLength': pack.packLength,
    'maxScore': pack.maxScore,
    'quality': quality.toJson(),
  };
}

/// One rejected candidate (generation, invariant, conflict or bandwidth).
class CandidateRejection {
  const new({
    required this.candidateIndex,
    required this.seed,
    required this.stationContinent,
    required this.variantNonce,
    required this.reasons,
    this.quality,
  });

  final int candidateIndex;
  final String seed;
  final String stationContinent;
  final String variantNonce;
  final List<String> reasons;
  final QualityVector? quality;

  Map<String, Object?> toJson() => <String, Object?>{
    'candidateIndex': candidateIndex,
    'seed': seed,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
    'reasons': reasons,
    if (quality != null) 'quality': quality!.toJson(),
  };
}

/// Measured per-continent candidate/acceptance statistics.
class ContinentStats {
  const new({
    required this.continent,
    required this.target,
    required this.candidates,
    required this.accepted,
    required this.rejectionReasons,
  });

  final String continent;
  final int target;
  final int candidates;
  final int accepted;
  final Map<String, int> rejectionReasons;

  double get acceptanceRate => candidates == 0 ? 0 : accepted / candidates;

  Map<String, Object?> toJson() => <String, Object?>{
    'continent': continent,
    'target': target,
    'candidates': candidates,
    'accepted': accepted,
    'acceptanceRate': acceptanceRate,
    'rejectionReasons': rejectionReasons,
  };
}

/// Complete measured + simulated result of one batch.
class BatchReport {
  const new({
    required this.inputs,
    required this.bandwidth,
    required this.qualityBaseline,
    required this.accepted,
    required this.rejections,
    required this.continentStats,
    required this.unsignedManifest,
    required this.seedPoolRows,
    required this.seedPoolDryRun,
    required this.simulation,
    required this.warnings,
  });

  final BatchInputs inputs;
  final QualityBandwidth bandwidth;
  final QualityBaseline? qualityBaseline;
  final List<AcceptedVariant> accepted;
  final List<CandidateRejection> rejections;
  final Map<String, ContinentStats> continentStats;
  final Map<String, Object?> unsignedManifest;
  final List<Map<String, Object?>> seedPoolRows;
  final Map<String, Object?> seedPoolDryRun;
  final SimulationReport simulation;
  final List<String> warnings;

  List<String> get packHashes =>
      accepted.map((variant) => variant.packHash).toList()..sort();

  Map<String, Object?> toJson() => <String, Object?>{
    'format': 'lb.batch_report.v1',
    'inputs': inputs.toJson(),
    'measured': <String, Object?>{
      'qualityBandwidth': bandwidth.toJson(),
      'qualityBaseline': qualityBaseline?.toJson(),
      'continentStats': <String, Object?>{
        for (final continent in kContinentCodes)
          continent: continentStats[continent]!.toJson(),
      },
      'packCount': accepted.length,
      'packHashes': packHashes,
      'acceptedVariants': <Object?>[
        for (final variant in accepted) variant.toJson(),
      ],
      'rejections': <Object?>[
        for (final rejection in rejections) rejection.toJson(),
      ],
      'unsignedManifest': unsignedManifest,
      'seedPoolDryRun': seedPoolDryRun,
    },
    'simulated': simulation.toJson(),
    'warnings': warnings,
  };
}
