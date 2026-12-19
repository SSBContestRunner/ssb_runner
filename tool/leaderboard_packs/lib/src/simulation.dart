import 'dart:math' as math;

import 'package:leaderboard_core/leaderboard_core.dart';

/// Version of the deterministic fairness simulation model.
const String kSimulationModelVersion = 'sim.v1';

/// One frozen simulated skill tier (reaction, typing, skip and mis-copy model).
class SimulationTier {
  const new({
    required this.id,
    required this.reactionMs,
    required this.reactionJitterMs,
    required this.typingMsPerChar,
    required this.typingJitterMs,
    required this.skipProbability,
    required this.callsignErrorProbability,
    required this.exchangeErrorProbability,
  });

  final String id;
  final int reactionMs;
  final int reactionJitterMs;
  final int typingMsPerChar;
  final int typingJitterMs;
  final double skipProbability;
  final double callsignErrorProbability;
  final double exchangeErrorProbability;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'reactionMs': reactionMs,
    'reactionJitterMs': reactionJitterMs,
    'typingMsPerChar': typingMsPerChar,
    'typingJitterMs': typingJitterMs,
    'skipProbability': skipProbability,
    'callsignErrorProbability': callsignErrorProbability,
    'exchangeErrorProbability': exchangeErrorProbability,
  };
}

/// Frozen skill tiers used by every fairness report.
const List<SimulationTier> kSimulationTiers = <SimulationTier>[
  SimulationTier(
    id: 'beginner',
    reactionMs: 1400,
    reactionJitterMs: 350,
    typingMsPerChar: 230,
    typingJitterMs: 60,
    skipProbability: 0.06,
    callsignErrorProbability: 0.10,
    exchangeErrorProbability: 0.07,
  ),
  SimulationTier(
    id: 'intermediate',
    reactionMs: 900,
    reactionJitterMs: 250,
    typingMsPerChar: 160,
    typingJitterMs: 40,
    skipProbability: 0.025,
    callsignErrorProbability: 0.045,
    exchangeErrorProbability: 0.025,
  ),
  SimulationTier(
    id: 'advanced',
    reactionMs: 600,
    reactionJitterMs: 180,
    typingMsPerChar: 120,
    typingJitterMs: 30,
    skipProbability: 0.01,
    callsignErrorProbability: 0.015,
    exchangeErrorProbability: 0.01,
  ),
];

/// Simulation sampling configuration. All values are reported with the model
/// version so every simulated figure is traceable to its sample size.
class SimulationConfig {
  const new({
    this.trialsPerPack = 3,
    this.runCounts = const <int>[3, 30, 300],
    this.opportunityReplicates = 20,
    this.dailyDecisionDays = 60,
    this.fairnessP95Threshold = 0.02,
    this.pickStrategyTargetRelativeGain = 0.01,
    this.maxRelativeConfidenceHalfWidth = 0.02,
    this.auditSeed = 'lb:v1:sim-audit',
    this.tiers = kSimulationTiers,
  });

  final int trialsPerPack;
  final List<int> runCounts;
  final int opportunityReplicates;
  final int dailyDecisionDays;
  final double fairnessP95Threshold;
  final double pickStrategyTargetRelativeGain;
  final double maxRelativeConfidenceHalfWidth;
  final String auditSeed;
  final List<SimulationTier> tiers;

  Map<String, Object?> toJson() => <String, Object?>{
    'modelVersion': kSimulationModelVersion,
    'trialsPerPack': trialsPerPack,
    'runCounts': runCounts,
    'opportunityReplicates': opportunityReplicates,
    'dailyDecisionDays': dailyDecisionDays,
    'fairnessP95Threshold': fairnessP95Threshold,
    'pickStrategyTargetRelativeGain': pickStrategyTargetRelativeGain,
    'maxRelativeConfidenceHalfWidth': maxRelativeConfidenceHalfWidth,
    'auditSeed': auditSeed,
    'tiers': <Object?>[for (final tier in tiers) tier.toJson()],
  };
}

/// One simulated run of a ranked pack by a player of one skill tier.
class SimulationTrialResult {
  const new({
    required this.verifiedScore,
    required this.verifiedQsoCount,
    required this.servedCount,
    required this.answerCount,
    required this.skippedCount,
    required this.wrongCallsignCount,
    required this.wrongExchangeCount,
  });

  final int verifiedScore;
  final int verifiedQsoCount;
  final int servedCount;
  final int answerCount;
  final int skippedCount;
  final int wrongCallsignCount;
  final int wrongExchangeCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'verifiedScore': verifiedScore,
    'verifiedQsoCount': verifiedQsoCount,
    'servedCount': servedCount,
    'answerCount': answerCount,
    'skippedCount': skippedCount,
    'wrongCallsignCount': wrongCallsignCount,
    'wrongExchangeCount': wrongExchangeCount,
  };
}

/// Simulates one 1800-second run using the real core settlement function.
///
/// The player hears the callsign and exchange audio durations computed from the
/// content latency manifest, waits a tier-specific reaction and typing time
/// drawn from the deterministic stream, may skip, and may mis-copy a callsign
/// or exchange. Every generated event stream satisfies the Protocol v1
/// timeline bounds before it is settled.
SimulationTrialResult simulateTrial({
  required RankedPack pack,
  required ContentLatencyManifest manifest,
  required SimulationTier tier,
  required LeaderboardRandom random,
  int durationMs = kDurationMs,
}) {
  final served = <ServedEvent>[];
  final answers = <AnswerEvent>[];
  var skippedCount = 0;
  var wrongCallsignCount = 0;
  var wrongExchangeCount = 0;
  var nextServeAt = 0;
  var ordinal = 0;
  while (ordinal < pack.packLength) {
    final serveAt = nextServeAt;
    if (serveAt >= durationMs) {
      break;
    }
    final item = pack.items[ordinal];
    served.add(ServedEvent(ordinal: ordinal, atMs: serveAt));
    final resolution = manifest.resolve(
      callsign: item.callsign,
      exchange: item.exchange,
      contestId: pack.contestId,
    );
    final audioMs = resolution.callsignAudioMs + resolution.exchangeAudioMs;
    if (random.nextUnit() < tier.skipProbability) {
      skippedCount++;
      nextServeAt = serveAt + item.minServeMs + random.nextInt(300);
      ordinal++;
      continue;
    }
    final reaction = _jittered(random, tier.reactionMs, tier.reactionJitterMs);
    final spokenExchangeDigits = math.max(3, item.exchange.length);
    final characterCount = item.callsign.length + spokenExchangeDigits;
    var typing = 0;
    for (var i = 0; i < characterCount; i++) {
      typing += _jittered(random, tier.typingMsPerChar, tier.typingJitterMs);
    }
    var responseMs = audioMs + reaction + typing;
    if (responseMs < item.minAnswerMs) {
      responseMs = item.minAnswerMs;
    }
    final answerAt = serveAt + responseMs;
    if (answerAt >= durationMs) {
      break;
    }
    final callErrorThreshold = math.min(
      0.5,
      tier.callsignErrorProbability * (item.callsign.length / 6),
    );
    final callError = random.nextUnit() < callErrorThreshold;
    final exchangeError = random.nextUnit() < tier.exchangeErrorProbability;
    final typedCallsign = callError
        ? _mutateCallsign(item.callsign, random)
        : item.callsign;
    final typedExchange = exchangeError
        ? _mutateExchange(item.exchange)
        : item.exchange;
    if (callError) {
      wrongCallsignCount++;
    }
    if (exchangeError) {
      wrongExchangeCount++;
    }
    answers.add(
      AnswerEvent(
        ordinal: ordinal,
        atMs: answerAt,
        callsign: typedCallsign,
        exchange: typedExchange,
      ),
    );
    final transitionMs = 150 + random.nextInt(250);
    final afterTransition = answerAt + transitionMs;
    final minNext = serveAt + item.minServeMs;
    nextServeAt = afterMinimum(afterTransition, minNext);
    ordinal++;
  }
  final settlement = settleVerified(
    pack: pack,
    stationContinent: pack.stationContinent,
    served: served,
    answers: answers,
  );
  return SimulationTrialResult(
    verifiedScore: settlement.verifiedScore,
    verifiedQsoCount: settlement.verifiedQsoCount,
    servedCount: served.length,
    answerCount: answers.length,
    skippedCount: skippedCount,
    wrongCallsignCount: wrongCallsignCount,
    wrongExchangeCount: wrongExchangeCount,
  );
}

int afterMinimum(int value, int minimum) => value > minimum ? value : minimum;

int _jittered(LeaderboardRandom random, int baseMs, int jitterMs) {
  if (jitterMs <= 0) {
    return baseMs;
  }
  final offset = random.nextInt(jitterMs * 2 + 1) - jitterMs;
  final value = baseMs + offset;
  return value > 0 ? value : 0;
}

String _mutateCallsign(String callsign, LeaderboardRandom random) {
  final chars = callsign.split('');
  final index = random.nextInt(chars.length);
  final original = chars[index];
  final code = original.codeUnitAt(0);
  String replacement;
  if (code >= 0x41 && code <= 0x5A) {
    replacement = String.fromCharCode(0x41 + ((code - 0x41 + 1) % 26));
  } else if (code >= 0x30 && code <= 0x39) {
    replacement = String.fromCharCode(0x30 + ((code - 0x30 + 1) % 10));
  } else {
    replacement = 'X';
  }
  if (replacement == original) {
    replacement = original == 'X' ? 'Y' : 'X';
  }
  chars[index] = replacement;
  return chars.join();
}

String _mutateExchange(String exchange) {
  final value = int.parse(exchange);
  final wrong = value >= 3000 ? 1 : value + 1;
  return wrong.toString();
}

/// Per-pack, per-tier repeated-trial summary.
class VariantSimulationSummary {
  const new({
    required this.packHash,
    required this.stationContinent,
    required this.tierId,
    required this.trials,
    required this.meanScore,
    required this.meanQsoCount,
    required this.meanServedCount,
    required this.meanAnswerCount,
    required this.scoreStdDev,
    required this.confidenceHalfWidth,
    required this.relativeConfidenceHalfWidth,
    required this.lowerScore,
    required this.upperScore,
    required this.trialScores,
    required this.maxScore,
  });

  final String packHash;
  final String stationContinent;
  final String tierId;
  final int trials;
  final double meanScore;
  final double meanQsoCount;
  final double meanServedCount;
  final double meanAnswerCount;
  final double scoreStdDev;
  final double confidenceHalfWidth;
  final double relativeConfidenceHalfWidth;
  final double lowerScore;
  final double upperScore;
  final List<int> trialScores;
  final int maxScore;

  Map<String, Object?> toJson() => <String, Object?>{
    'packHash': packHash,
    'stationContinent': stationContinent,
    'tier': tierId,
    'trials': trials,
    'meanScore': meanScore,
    'meanQsoCount': meanQsoCount,
    'meanServedCount': meanServedCount,
    'meanAnswerCount': meanAnswerCount,
    'scoreStdDev': scoreStdDev,
    'confidenceHalfWidth': confidenceHalfWidth,
    'relativeConfidenceHalfWidth': relativeConfidenceHalfWidth,
    'confidenceInterval95': <String, Object?>{
      'lower': lowerScore,
      'upper': upperScore,
    },
    'trialScores': trialScores,
  };
}

class FairnessCell {
  const new({
    required this.continent,
    required this.tierId,
    required this.variants,
    required this.samples,
    required this.meanScore,
    required this.meanRelativeDeviation,
    required this.p95RelativeDeviation,
    required this.maxRelativeDeviation,
    required this.maxRelativeConfidenceHalfWidth,
    required this.passed,
  });

  final String continent;
  final String tierId;
  final int variants;
  final int samples;
  final double meanScore;
  final double meanRelativeDeviation;
  final double p95RelativeDeviation;
  final double maxRelativeDeviation;
  final double maxRelativeConfidenceHalfWidth;
  final bool passed;

  Map<String, Object?> toJson() => <String, Object?>{
    'continent': continent,
    'tier': tierId,
    'variants': variants,
    'samples': samples,
    'meanScore': meanScore,
    'meanRelativeDeviation': meanRelativeDeviation,
    'p95RelativeDeviation': p95RelativeDeviation,
    'maxRelativeDeviation': maxRelativeDeviation,
    'maxRelativeConfidenceHalfWidth': maxRelativeConfidenceHalfWidth,
    'passed': passed,
  };
}

class FairnessOutlier {
  const new({
    required this.packHash,
    required this.continent,
    required this.tierId,
    required this.relativeDeviation,
    required this.meanScore,
  });

  final String packHash;
  final String continent;
  final String tierId;
  final double relativeDeviation;
  final double meanScore;

  Map<String, Object?> toJson() => <String, Object?>{
    'packHash': packHash,
    'continent': continent,
    'tier': tierId,
    'relativeDeviation': relativeDeviation,
    'meanScore': meanScore,
  };
}

class FairnessReport {
  const new({
    required this.threshold,
    required this.precisionThreshold,
    required this.precisionSufficient,
    required this.passed,
    required this.overallP95RelativeDeviation,
    required this.pooledMeanByTier,
    required this.cells,
    required this.outliers,
    required this.insufficientPrecisionVariants,
  });

  final double threshold;
  final double precisionThreshold;
  final bool precisionSufficient;
  final bool passed;
  final double overallP95RelativeDeviation;
  final Map<String, double> pooledMeanByTier;
  final List<FairnessCell> cells;
  final List<FairnessOutlier> outliers;
  final List<String> insufficientPrecisionVariants;

  Map<String, Object?> toJson() => <String, Object?>{
    'thresholdP95RelativeDeviation': threshold,
    'precisionThresholdRelativeHalfWidth': precisionThreshold,
    'precisionSufficient': precisionSufficient,
    'passed': passed,
    'overallP95RelativeDeviation': overallP95RelativeDeviation,
    'pooledMeanByTier': pooledMeanByTier,
    'cells': <Object?>[for (final cell in cells) cell.toJson()],
    'outliers': <Object?>[for (final outlier in outliers) outlier.toJson()],
    'insufficientPrecisionVariants': insufficientPrecisionVariants,
  };
}

class PickStrategyCell {
  const new({
    required this.continent,
    required this.tierId,
    required this.variants,
    required this.days,
    required this.visibleThresholdMaxScore,
    required this.firstPackMeanScore,
    required this.discardStrategyMeanScore,
    required this.relativeGain,
    required this.passed,
  });

  final String continent;
  final String tierId;
  final int variants;
  final int days;
  final double visibleThresholdMaxScore;
  final double firstPackMeanScore;
  final double discardStrategyMeanScore;
  final double relativeGain;
  final bool passed;

  Map<String, Object?> toJson() => <String, Object?>{
    'continent': continent,
    'tier': tierId,
    'variants': variants,
    'days': days,
    'visibleThresholdMaxScore': visibleThresholdMaxScore,
    'firstPackMeanScore': firstPackMeanScore,
    'discardStrategyMeanScore': discardStrategyMeanScore,
    'relativeGain': relativeGain,
    'passed': passed,
  };
}

class PickStrategyReport {
  const new({
    required this.targetRelativeGain,
    required this.maxRelativeGain,
    required this.passed,
    required this.cells,
    required this.visibleInfoModel,
  });

  final double targetRelativeGain;
  final double maxRelativeGain;
  final bool passed;
  final List<PickStrategyCell> cells;
  final String visibleInfoModel;

  Map<String, Object?> toJson() => <String, Object?>{
    'visibleInfoModel': visibleInfoModel,
    'targetRelativeGain': targetRelativeGain,
    'maxRelativeGain': maxRelativeGain,
    'passed': passed,
    'cells': <Object?>[for (final cell in cells) cell.toJson()],
  };
}

class OpportunityReport {
  const new({
    required this.tierId,
    required this.runs,
    required this.replicates,
    required this.meanBestThree,
    required this.stdDevBestThree,
    required this.p05BestThree,
    required this.p95BestThree,
    required this.spreadP95P05,
    required this.relativeSpreadP95P05,
  });

  final String tierId;
  final int runs;
  final int replicates;
  final double meanBestThree;
  final double stdDevBestThree;
  final double p05BestThree;
  final double p95BestThree;
  final double spreadP95P05;
  final double relativeSpreadP95P05;

  Map<String, Object?> toJson() => <String, Object?>{
    'tier': tierId,
    'runs': runs,
    'replicates': replicates,
    'meanBestThree': meanBestThree,
    'stdDevBestThree': stdDevBestThree,
    'p05BestThree': p05BestThree,
    'p95BestThree': p95BestThree,
    'spreadP95P05': spreadP95P05,
    'relativeSpreadP95P05': relativeSpreadP95P05,
  };
}

/// Complete simulated report for a batch.
class SimulationReport {
  const new({
    required this.modelVersion,
    required this.config,
    required this.variantSummaries,
    required this.fairness,
    required this.pickStrategy,
    required this.opportunities,
  });

  final String modelVersion;
  final SimulationConfig config;
  final List<VariantSimulationSummary> variantSummaries;
  final FairnessReport fairness;
  final PickStrategyReport pickStrategy;
  final List<OpportunityReport> opportunities;

  Map<String, Object?> toJson() => <String, Object?>{
    'modelVersion': modelVersion,
    'config': config.toJson(),
    'variantSummaries': <Object?>[
      for (final summary in variantSummaries) summary.toJson(),
    ],
    'fairness': fairness.toJson(),
    'pickStrategy': pickStrategy.toJson(),
    'opportunities': <Object?>[
      for (final opportunity in opportunities) opportunity.toJson(),
    ],
  };
}

/// Runs the full deterministic fairness, pick-strategy and opportunity report.
SimulationReport runSimulationReport({
  required List<RankedPack> packs,
  required ContentLatencyManifest manifest,
  SimulationConfig config = const SimulationConfig(),
}) {
  if (packs.isEmpty) {
    throw ArgumentError.value(packs, 'packs', 'must not be empty');
  }
  if (config.trialsPerPack < 1) {
    throw ArgumentError.value(config.trialsPerPack, 'trialsPerPack');
  }
  final summaries = <VariantSimulationSummary>[];
  final scoresByPackTier = <String, Map<String, List<int>>>{};
  for (final pack in packs) {
    final byTier = <String, List<int>>{};
    for (final tier in config.tiers) {
      final trialScores = <int>[];
      var qsoTotal = 0;
      var servedTotal = 0;
      var answerTotal = 0;
      for (var trial = 0; trial < config.trialsPerPack; trial++) {
        final random = LeaderboardRandom.fromDomain(
          'lb:v1:$kSimulationModelVersion|${config.auditSeed}|'
          '${pack.packHash}|${tier.id}|$trial',
        );
        final result = simulateTrial(
          pack: pack,
          manifest: manifest,
          tier: tier,
          random: random,
        );
        trialScores.add(result.verifiedScore);
        qsoTotal += result.verifiedQsoCount;
        servedTotal += result.servedCount;
        answerTotal += result.answerCount;
      }
      byTier[tier.id] = trialScores;
      final mean = _mean(trialScores.map((v) => v.toDouble()).toList());
      final std = _sampleStdDev(
        trialScores.map((v) => v.toDouble()).toList(),
        mean,
      );
      final halfWidth = 1.96 * std / math.sqrt(trialScores.length);
      summaries.add(
        VariantSimulationSummary(
          packHash: pack.packHash,
          stationContinent: pack.stationContinent,
          tierId: tier.id,
          trials: trialScores.length,
          meanScore: mean,
          meanQsoCount: qsoTotal / trialScores.length,
          meanServedCount: servedTotal / trialScores.length,
          meanAnswerCount: answerTotal / trialScores.length,
          scoreStdDev: std,
          confidenceHalfWidth: halfWidth,
          relativeConfidenceHalfWidth: mean > 0 ? halfWidth / mean : 0,
          lowerScore: mean - halfWidth,
          upperScore: mean + halfWidth,
          trialScores: List.unmodifiable(trialScores),
          maxScore: pack.maxScore,
        ),
      );
    }
    scoresByPackTier[pack.packHash] = byTier;
  }
  final fairness = _buildFairness(
    packs: packs,
    summaries: summaries,
    config: config,
  );
  final pickStrategy = _buildPickStrategy(
    packs: packs,
    summaries: summaries,
    config: config,
  );
  final opportunities = _buildOpportunities(
    packs: packs,
    config: config,
    scoresByPackTier: scoresByPackTier,
  );
  return SimulationReport(
    modelVersion: kSimulationModelVersion,
    config: config,
    variantSummaries: List.unmodifiable(summaries),
    fairness: fairness,
    pickStrategy: pickStrategy,
    opportunities: List.unmodifiable(opportunities),
  );
}

FairnessReport _buildFairness({
  required List<RankedPack> packs,
  required List<VariantSimulationSummary> summaries,
  required SimulationConfig config,
}) {
  final packsByContinents = _groupPacksByContinent(packs);
  final summariesByTier = <String, List<VariantSimulationSummary>>{
    for (final tier in config.tiers) tier.id: <VariantSimulationSummary>[],
  };
  for (final summary in summaries) {
    summariesByTier[summary.tierId]!.add(summary);
  }
  final pooledMeanByTier = <String, double>{};
  final cells = <FairnessCell>[];
  final outliers = <FairnessOutlier>[];
  final allDeviations = <double>[];
  final insufficientPrecision = <String>{};
  var allPrecisionSufficient = true;

  for (final tier in config.tiers) {
    final tierSummaries = summariesByTier[tier.id]!;
    final continentMeans = <String, double>{};
    for (final continent in kContinentCodes) {
      final continentPacks = packsByContinents[continent]!;
      final scores = <double>[];
      for (final pack in continentPacks) {
        final summary = tierSummaries.firstWhere(
          (item) => item.packHash == pack.packHash && item.tierId == tier.id,
        );
        scores.add(summary.meanScore);
      }
      continentMeans[continent] = scores.isEmpty ? 0 : _mean(scores);
    }
    final poolMean = _mean(continentMeans.values.toList());
    pooledMeanByTier[tier.id] = poolMean;
    for (final continent in kContinentCodes) {
      final continentPacks = packsByContinents[continent]!;
      final deviations = <double>[];
      var maxRelativeHalfWidth = 0.0;
      for (final pack in continentPacks) {
        final summary = tierSummaries.firstWhere(
          (item) => item.packHash == pack.packHash && item.tierId == tier.id,
        );
        if (!_precisionOk(summary, config, insufficientPrecision)) {
          allPrecisionSufficient = false;
        }
        if (summary.relativeConfidenceHalfWidth > maxRelativeHalfWidth) {
          maxRelativeHalfWidth = summary.relativeConfidenceHalfWidth;
        }
        if (poolMean <= 0) {
          deviations.add(1);
          continue;
        }
        final deviation = (summary.meanScore - poolMean).abs() / poolMean;
        deviations.add(deviation);
        allDeviations.add(deviation);
        if (deviation >= config.fairnessP95Threshold) {
          outliers.add(
            FairnessOutlier(
              packHash: summary.packHash,
              continent: continent,
              tierId: tier.id,
              relativeDeviation: deviation,
              meanScore: summary.meanScore,
            ),
          );
        }
      }
      final p95 = deviations.isEmpty ? 0.0 : _percentile(deviations, 0.95);
      final cellPassed =
          deviations.isNotEmpty &&
          poolMean > 0 &&
          p95 < config.fairnessP95Threshold &&
          maxRelativeHalfWidth <= config.maxRelativeConfidenceHalfWidth;
      cells.add(
        FairnessCell(
          continent: continent,
          tierId: tier.id,
          variants: continentPacks.length,
          samples: continentPacks.length * config.trialsPerPack,
          meanScore: continentMeans[continent] ?? 0,
          meanRelativeDeviation: deviations.isEmpty ? 0 : _mean(deviations),
          p95RelativeDeviation: p95,
          maxRelativeDeviation: deviations.isEmpty
              ? 0
              : deviations.reduce(math.max),
          maxRelativeConfidenceHalfWidth: maxRelativeHalfWidth,
          passed: cellPassed,
        ),
      );
    }
  }
  final overallP95 = allDeviations.isEmpty
      ? 1.0
      : _percentile(allDeviations, 0.95);
  final allCellsPassed = cells.every((cell) => cell.passed);
  final passed =
      allCellsPassed &&
      overallP95 < config.fairnessP95Threshold &&
      allPrecisionSufficient &&
      pooledMeanByTier.values.every((value) => value > 0);
  outliers.sort((a, b) => b.relativeDeviation.compareTo(a.relativeDeviation));
  return FairnessReport(
    threshold: config.fairnessP95Threshold,
    precisionThreshold: config.maxRelativeConfidenceHalfWidth,
    precisionSufficient: allPrecisionSufficient,
    passed: passed,
    overallP95RelativeDeviation: overallP95,
    pooledMeanByTier: pooledMeanByTier,
    cells: List.unmodifiable(cells),
    outliers: List.unmodifiable(outliers),
    insufficientPrecisionVariants: insufficientPrecision.toList()..sort(),
  );
}

bool _precisionOk(
  VariantSimulationSummary summary,
  SimulationConfig config,
  Set<String> insufficient,
) {
  final ok =
      summary.trials >= 2 &&
      summary.meanScore > 0 &&
      summary.relativeConfidenceHalfWidth <=
          config.maxRelativeConfidenceHalfWidth;
  if (!ok) {
    insufficient.add('${summary.packHash}:${summary.tierId}');
  }
  return ok;
}

PickStrategyReport _buildPickStrategy({
  required List<RankedPack> packs,
  required List<VariantSimulationSummary> summaries,
  required SimulationConfig config,
}) {
  final packsByContinents = _groupPacksByContinent(packs);
  final allMaxScores = <double>[
    for (final pack in packs) pack.maxScore.toDouble(),
  ]..sort();
  final visibleThreshold = _median(allMaxScores);
  final cells = <PickStrategyCell>[];
  for (final continent in kContinentCodes) {
    final continentPacks = packsByContinents[continent]!;
    if (continentPacks.isEmpty) {
      continue;
    }
    final sortedPacks = List<RankedPack>.of(continentPacks)
      ..sort((a, b) => a.packHash.compareTo(b.packHash));
    for (final tier in config.tiers) {
      final random = LeaderboardRandom.fromDomain(
        'lb:v1:$kSimulationModelVersion|${config.auditSeed}|pick|'
        '$continent|${tier.id}',
      );
      var firstTotal = 0.0;
      var strategyTotal = 0.0;
      for (var day = 0; day < config.dailyDecisionDays; day++) {
        final draws = <RankedPack>[
          for (var i = 0; i < 3; i++)
            sortedPacks[random.nextInt(sortedPacks.length)],
        ];
        final firstScore = _meanForPackTier(summaries, draws[0], tier.id);
        final RankedPack chosen;
        if (draws[0].maxScore >= visibleThreshold) {
          chosen = draws[0];
        } else if (draws[1].maxScore >= visibleThreshold) {
          chosen = draws[1];
        } else {
          chosen = draws[2];
        }
        firstTotal += firstScore;
        strategyTotal += _meanForPackTier(summaries, chosen, tier.id);
      }
      final firstMean = firstTotal / config.dailyDecisionDays;
      final strategyMean = strategyTotal / config.dailyDecisionDays;
      final gain = firstMean > 0 ? (strategyMean - firstMean) / firstMean : 0.0;
      cells.add(
        PickStrategyCell(
          continent: continent,
          tierId: tier.id,
          variants: sortedPacks.length,
          days: config.dailyDecisionDays,
          visibleThresholdMaxScore: visibleThreshold,
          firstPackMeanScore: firstMean,
          discardStrategyMeanScore: strategyMean,
          relativeGain: gain,
          passed: gain < config.pickStrategyTargetRelativeGain,
        ),
      );
    }
  }
  final maxGain = cells.isEmpty
      ? 0.0
      : cells.map((cell) => cell.relativeGain).reduce(math.max);
  return PickStrategyReport(
    targetRelativeGain: config.pickStrategyTargetRelativeGain,
    maxRelativeGain: maxGain,
    passed:
        cells.every((cell) => cell.passed) &&
        maxGain < config.pickStrategyTargetRelativeGain,
    cells: List.unmodifiable(cells),
    visibleInfoModel:
        'sequential 3-pack daily decision; visible info is pack.maxScore; '
        'discard at most two packs when maxScore < pool median maxScore',
  );
}

double _meanForPackTier(
  List<VariantSimulationSummary> summaries,
  RankedPack pack,
  String tierId,
) {
  for (final summary in summaries) {
    if (summary.packHash == pack.packHash && summary.tierId == tierId) {
      return summary.meanScore;
    }
  }
  return 0;
}

List<OpportunityReport> _buildOpportunities({
  required List<RankedPack> packs,
  required SimulationConfig config,
  required Map<String, Map<String, List<int>>> scoresByPackTier,
}) {
  final packsByContinents = _groupPacksByContinent(packs);
  final availableContinents = <String>[
    for (final continent in kContinentCodes)
      if (packsByContinents[continent]!.isNotEmpty) continent,
  ];
  if (availableContinents.isEmpty) {
    return const <OpportunityReport>[];
  }
  final reports = <OpportunityReport>[];
  for (final tier in config.tiers) {
    for (final runs in config.runCounts) {
      if (runs < 3) {
        continue;
      }
      final random = LeaderboardRandom.fromDomain(
        'lb:v1:$kSimulationModelVersion|${config.auditSeed}|opportunity|'
        '${tier.id}|$runs',
      );
      final bestThreeAverages = <double>[];
      for (
        var replicate = 0;
        replicate < config.opportunityReplicates;
        replicate++
      ) {
        final scores = <double>[];
        for (var run = 0; run < runs; run++) {
          final continent =
              availableContinents[random.nextInt(availableContinents.length)];
          final continentPacks = packsByContinents[continent]!;
          final pack = continentPacks[random.nextInt(continentPacks.length)];
          final trials = scoresByPackTier[pack.packHash]![tier.id]!;
          scores.add(trials[random.nextInt(trials.length)].toDouble());
        }
        scores.sort((a, b) => b.compareTo(a));
        bestThreeAverages.add((scores[0] + scores[1] + scores[2]) / 3);
      }
      final mean = _mean(bestThreeAverages);
      final std = _sampleStdDev(bestThreeAverages, mean);
      final p05 = _percentile(bestThreeAverages, 0.05);
      final p95 = _percentile(bestThreeAverages, 0.95);
      final spread = p95 - p05;
      reports.add(
        OpportunityReport(
          tierId: tier.id,
          runs: runs,
          replicates: config.opportunityReplicates,
          meanBestThree: mean,
          stdDevBestThree: std,
          p05BestThree: p05,
          p95BestThree: p95,
          spreadP95P05: spread,
          relativeSpreadP95P05: mean > 0 ? spread / mean : 0,
        ),
      );
    }
  }
  return reports;
}

Map<String, List<RankedPack>> _groupPacksByContinent(List<RankedPack> packs) {
  final grouped = <String, List<RankedPack>>{
    for (final continent in kContinentCodes) continent: <RankedPack>[],
  };
  for (final pack in packs) {
    grouped[pack.stationContinent]!.add(pack);
  }
  return grouped;
}

double _mean(List<double> values) {
  if (values.isEmpty) {
    return 0;
  }
  return values.reduce((a, b) => a + b) / values.length;
}

double _sampleStdDev(List<double> values, double mean) {
  if (values.length < 2) {
    return 0;
  }
  var sum = 0.0;
  for (final value in values) {
    final diff = value - mean;
    sum += diff * diff;
  }
  return math.sqrt(sum / (values.length - 1));
}

double _median(List<double> sortedValues) {
  if (sortedValues.isEmpty) {
    return 0;
  }
  final copy = List<double>.of(sortedValues)..sort();
  final middle = copy.length ~/ 2;
  if (copy.length.isOdd) {
    return copy[middle];
  }
  return (copy[middle - 1] + copy[middle]) / 2;
}

double _percentile(List<double> values, double fraction) {
  final sorted = List<double>.of(values)..sort();
  final rank = (fraction * sorted.length).ceil();
  final index = rank <= 1 ? 0 : rank - 1;
  return sorted[index.clamp(0, sorted.length - 1)];
}
