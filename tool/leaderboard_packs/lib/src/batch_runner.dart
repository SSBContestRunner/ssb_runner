import 'dart:math' as math;

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/batch_metadata.dart';
import 'package:ssb_leaderboard_packs/src/batch_random.dart';
import 'package:ssb_leaderboard_packs/src/batch_types.dart';
import 'package:ssb_leaderboard_packs/src/callsign_pool.dart';
import 'package:ssb_leaderboard_packs/src/manifest_tools.dart';
import 'package:ssb_leaderboard_packs/src/quality.dart';
import 'package:ssb_leaderboard_packs/src/simulation.dart';

/// Runs candidate generation, absolute bandwidth filtering, manifest and
/// seed-pool metadata assembly and the deterministic simulation report.
///
/// Nothing is written to disk or production storage; callers export the
/// returned [BatchReport] and accepted pack bytes.
BatchReport runBatch({
  required BatchInputs inputs,
  required PoolIndex pool,
  required ContentLatencyManifest manifest,
  required BatchRandomSource random,
  SimulationConfig? simulationConfig,
}) {
  _validateInputs(inputs, manifest);
  final latencyResolver = contentLatencyResolver(manifest);
  final generator = RankedPackGenerator(
    pool: pool.toPoolEntries(),
    latencyResolver: latencyResolver,
    versions: PackVersions(
      rulesetVersion: inputs.rulesetVersion,
      contentVersion: inputs.contentVersion,
      generatorVersion: inputs.generatorVersion,
      seedPoolVersion: inputs.seedPoolVersion,
    ),
    packLength: inputs.packLength,
  );
  final bandwidth = QualityBandwidth(version: inputs.qualityBandwidthVersion);
  final candidates = <_PendingCandidate>[];
  final usedSeeds = <String>{};
  final usedNonces = <String>{};
  final fixedBaseline = inputs.qualityBaselineOverride;
  final maxTarget = inputs.targetCountsPerContinent.values.fold<int>(
    0,
    math.max,
  );
  var nextCandidateIndex = 0;

  void generateCandidate() {
    final candidateIndex = nextCandidateIndex++;
    final rawSeed = random.nextQuestionSeed();
    final seed = rawSeed.toString();
    final seedInvalid = rawSeed < 0 || rawSeed > 9007199254740991;
    final nonces = <String>[
      for (var i = 0; i < kContinentCodes.length; i++)
        random.nextVariantNonce(),
    ];
    final seedConflict =
        seedInvalid ||
        !usedSeeds.add(seed) ||
        nonces.any((nonce) => !usedNonces.add(nonce));
    for (var i = 0; i < kContinentCodes.length; i++) {
      final continent = kContinentCodes[i];
      final nonce = nonces[i];
      final structuralReasons = <String>[];
      if (seedConflict) {
        structuralReasons.add(
          seedInvalid ? 'seed_invalid' : 'seed_or_nonce_conflict',
        );
      }
      RankedPack? pack;
      QualityVector? quality;
      if (structuralReasons.isEmpty) {
        try {
          pack = generator.generate(
            questionSeed: seed,
            stationContinent: continent,
            variantNonce: nonce,
          );
          ensureUniqueTruthCallsigns(pack);
          if (inputs.enforceDurationCoverage && !packCoversDuration(pack)) {
            structuralReasons.add('duration_coverage_insufficient');
          }
          if (inputs.historyPackHashes.contains(pack.packHash)) {
            structuralReasons.add('pack_hash_conflict');
          }
          quality = computeQualityVector(pack: pack, pool: pool);
        } on LeaderboardGenerationException catch (error) {
          structuralReasons.add(error.code);
        } on FormatException {
          structuralReasons.add('pack_invalid');
        }
      }
      candidates.add(
        _PendingCandidate(
          candidateIndex: candidateIndex,
          seed: seed,
          stationContinent: continent,
          variantNonce: nonce,
          pack: pack,
          quality: quality,
          structuralReasons: structuralReasons,
        ),
      );
    }
  }

  ({List<AcceptedVariant> accepted, List<CandidateRejection> rejected})
  evaluate() {
    final qualityVectors = <QualityVector>[
      for (final candidate in candidates)
        if (candidate.quality != null) candidate.quality!,
    ];
    var baseline = fixedBaseline;
    if (baseline == null && qualityVectors.isNotEmpty) {
      baseline = baselineFromCandidates(
        qualityVectors,
        history: inputs.historyPoolStats,
      );
    }
    final packHashCounts = <String, int>{};
    for (final candidate in candidates) {
      final hash = candidate.pack?.packHash;
      if (hash != null) {
        packHashCounts[hash] = (packHashCounts[hash] ?? 0) + 1;
      }
    }
    final accepted = <AcceptedVariant>[];
    final rejected = <CandidateRejection>[];
    for (final candidate in candidates) {
      final reasons = <String>[...candidate.structuralReasons];
      final pack = candidate.pack;
      final quality = candidate.quality;
      if (reasons.isEmpty && pack != null && quality != null) {
        if ((packHashCounts[pack.packHash] ?? 0) > 1) {
          reasons.add('pack_hash_conflict');
        }
        if (baseline != null) {
          reasons.addAll(
            evaluateQualityBandwidth(
              vector: quality,
              baseline: baseline,
              bandwidth: bandwidth,
            ),
          );
        } else {
          reasons.add('quality_baseline_invalid');
        }
      }
      if (reasons.isEmpty && pack != null && quality != null) {
        accepted.add(
          AcceptedVariant(
            candidateIndex: candidate.candidateIndex,
            seed: candidate.seed,
            variantNonce: candidate.variantNonce,
            pack: pack,
            quality: quality,
          ),
        );
      } else {
        rejected.add(
          CandidateRejection(
            candidateIndex: candidate.candidateIndex,
            seed: candidate.seed,
            stationContinent: candidate.stationContinent,
            variantNonce: candidate.variantNonce,
            reasons: reasons.isEmpty ? const <String>['rejected'] : reasons,
            quality: quality,
          ),
        );
      }
    }
    return (accepted: accepted, rejected: rejected);
  }

  bool targetsMet(List<AcceptedVariant> accepted) {
    for (final continent in kContinentCodes) {
      final target = inputs.targetCountsPerContinent[continent] ?? 0;
      final count = accepted
          .where((variant) => variant.stationContinent == continent)
          .length;
      if (count < target) {
        return false;
      }
    }
    return true;
  }

  final initialWave = fixedBaseline != null
      ? 1
      : math.max(1, math.min(inputs.maxCandidatesPerContinent, maxTarget));
  for (var i = 0; i < initialWave; i++) {
    generateCandidate();
  }
  final firstEvaluation = evaluate();
  var accepted = firstEvaluation.accepted;
  var rejected = firstEvaluation.rejected;
  while (!targetsMet(accepted) &&
      nextCandidateIndex < inputs.maxCandidatesPerContinent) {
    generateCandidate();
    final evaluation = evaluate();
    accepted = evaluation.accepted;
    rejected = evaluation.rejected;
  }
  final finalBaseline = fixedBaseline ?? _resolveBaseline(inputs, candidates);
  final warnings = <String>[];
  final continentStats = <String, ContinentStats>{};
  for (final continent in kContinentCodes) {
    final target = inputs.targetCountsPerContinent[continent] ?? 0;
    final candidateCount = candidates
        .where((candidate) => candidate.stationContinent == continent)
        .length;
    final acceptedCount = accepted
        .where((variant) => variant.stationContinent == continent)
        .length;
    final reasonCounts = <String, int>{};
    for (final rejection in rejected) {
      if (rejection.stationContinent != continent) {
        continue;
      }
      for (final reason in rejection.reasons) {
        reasonCounts[reason] = (reasonCounts[reason] ?? 0) + 1;
      }
    }
    if (acceptedCount == 0) {
      warnings.add('no_accepted_variant_for_$continent');
    }
    if (acceptedCount > target && target > 0) {
      warnings.add('accepted_${continent}_exceeds_target');
    }
    continentStats[continent] = ContinentStats(
      continent: continent,
      target: target,
      candidates: candidateCount,
      accepted: acceptedCount,
      rejectionReasons: <String, int>{
        for (final key in reasonCounts.keys.toList()..sort())
          key: reasonCounts[key]!,
      },
    );
  }
  if (inputs.requireAllContinents) {
    final missing = <String>[
      for (final continent in kContinentCodes)
        if (continentStats[continent]!.accepted == 0) continent,
    ];
    if (missing.isNotEmpty) {
      throw StateError(
        'Batch could not satisfy required continents: ${missing.join(', ')}',
      );
    }
  }
  final entries = <ManifestEntry>[
    for (final variant in accepted) ManifestEntry.fromPack(variant.pack),
  ];
  final unsignedManifest = buildUnsignedManifest(
    entries: entries,
    manifestVersion: inputs.manifestVersion,
    issuedAt: inputs.manifestIssuedAt,
    expiresAt: inputs.manifestExpiresAt,
    minManifestVersion: inputs.manifestMinVersion,
  );
  final seedPoolRows = buildSeedPoolRows(
    accepted: accepted,
    poolEpoch: inputs.poolEpoch,
    manifestVersion: inputs.manifestVersion,
    pickRankGenerator: PickRankGenerator(nextUint32: random.nextUint32),
    historyPackHashes: inputs.historyPackHashes.toSet(),
  );
  final dryRunValidation = validateSeedPoolDryRun(
    seedPoolRows,
    historyPackHashes: inputs.historyPackHashes.toSet(),
    requireAllContinents: inputs.requireAllContinents,
  );
  if (!dryRunValidation.valid) {
    throw StateError(
      'Seed-pool dry-run validation failed: '
      '${dryRunValidation.issues.map((issue) => issue.code).join(', ')}',
    );
  }
  final seedPoolDryRun = <String, Object?>{
    'format': 'lb.seed_pool_dry_run.v1',
    'poolEpoch': inputs.poolEpoch,
    'writesProductionD1': false,
    'rowCount': seedPoolRows.length,
    'rows': <Object?>[for (final row in seedPoolRows) row.toJson()],
    'validation': dryRunValidation.toJson(),
  };
  final config =
      simulationConfig ??
      const SimulationConfig(
        trialsPerPack: 1,
        opportunityReplicates: 5,
        dailyDecisionDays: 12,
      );
  final simulation = runSimulationReport(
    packs: <RankedPack>[for (final variant in accepted) variant.pack],
    manifest: manifest,
    config: config,
  );
  if (!simulation.fairness.passed) {
    warnings.add('simulation_fairness_not_passed');
  }
  if (!simulation.fairness.precisionSufficient) {
    warnings.add('simulation_precision_insufficient');
  }
  if (!simulation.pickStrategy.passed) {
    warnings.add('simulation_pick_strategy_gain_not_met');
  }
  return BatchReport(
    inputs: inputs,
    bandwidth: bandwidth,
    qualityBaseline: finalBaseline,
    accepted: List.unmodifiable(accepted),
    rejections: List.unmodifiable(rejected),
    continentStats: Map.unmodifiable(continentStats),
    unsignedManifest: unsignedManifest,
    seedPoolRows: List.unmodifiable(<Map<String, Object?>>[
      for (final row in seedPoolRows) row.toJson(),
    ]),
    seedPoolDryRun: seedPoolDryRun,
    simulation: simulation,
    warnings: List.unmodifiable(warnings),
  );
}

QualityBaseline? _resolveBaseline(
  BatchInputs inputs,
  List<_PendingCandidate> candidates,
) {
  if (inputs.qualityBaselineOverride != null) {
    return inputs.qualityBaselineOverride;
  }
  final qualityVectors = <QualityVector>[
    for (final candidate in candidates)
      if (candidate.quality != null) candidate.quality!,
  ];
  if (qualityVectors.isEmpty) {
    return null;
  }
  return baselineFromCandidates(
    qualityVectors,
    history: inputs.historyPoolStats,
  );
}

void _validateInputs(BatchInputs inputs, ContentLatencyManifest manifest) {
  if (inputs.contentVersion != manifest.contentVersion) {
    throw ArgumentError(
      'Batch contentVersion ${inputs.contentVersion} does not match '
      'manifest ${manifest.contentVersion}',
    );
  }
  if (inputs.contentVersion != kContentVersion) {
    throw ArgumentError('Unsupported contentVersion ${inputs.contentVersion}');
  }
  if (inputs.contentLatencyManifestSha256.isEmpty) {
    throw ArgumentError('contentLatencyManifestSha256 must be set');
  }
  if (inputs.qualityBandwidthVersion != kQualityBandwidthVersion) {
    throw ArgumentError(
      'Unsupported qualityBandwidthVersion ${inputs.qualityBandwidthVersion}',
    );
  }
  if (inputs.simulationModelVersion != kSimulationModelVersion) {
    throw ArgumentError(
      'Unsupported simulationModelVersion ${inputs.simulationModelVersion}',
    );
  }
  if (inputs.poolEpoch < 1) {
    throw ArgumentError.value(inputs.poolEpoch, 'poolEpoch');
  }
  if (inputs.maxCandidatesPerContinent < 1) {
    throw ArgumentError.value(
      inputs.maxCandidatesPerContinent,
      'maxCandidatesPerContinent',
    );
  }
  if (inputs.packLength < kPackLengthStep ||
      inputs.packLength % kPackLengthStep != 0) {
    throw ArgumentError.value(inputs.packLength, 'packLength');
  }
  for (final continent in kContinentCodes) {
    final target = inputs.targetCountsPerContinent[continent];
    if (target == null || target < 0) {
      throw ArgumentError(
        'targetCountsPerContinent must define a non-negative count for '
        '$continent',
      );
    }
  }
  if (inputs.targetCountsPerContinent.values.every((count) => count == 0)) {
    throw ArgumentError('At least one continent target must be positive');
  }
  if (inputs.manifestMinVersion < 1 ||
      inputs.manifestMinVersion > inputs.manifestVersion) {
    throw ArgumentError('Invalid manifest version range');
  }
  if (inputs.manifestExpiresAt <= inputs.manifestIssuedAt) {
    throw ArgumentError('manifestExpiresAt must exceed manifestIssuedAt');
  }
}

class _PendingCandidate {
  const new({
    required this.candidateIndex,
    required this.seed,
    required this.stationContinent,
    required this.variantNonce,
    required this.pack,
    required this.quality,
    required this.structuralReasons,
  });

  final int candidateIndex;
  final String seed;
  final String stationContinent;
  final String variantNonce;
  final RankedPack? pack;
  final QualityVector? quality;
  final List<String> structuralReasons;
}
