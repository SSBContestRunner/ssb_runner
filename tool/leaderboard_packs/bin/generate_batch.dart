import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';

/// Offline pack batch generator.
///
/// Writes a batch report (measured + simulated sections), unsigned LBP1 packs,
/// the packHash list, the unsigned manifest, seed-pool dry-run rows and the
/// seed plan used for replay. It never writes production D1 or R2 and never
/// loads a signing key.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('out', help: 'Output directory (required).')
    ..addOption('repo-root', help: 'Repository root override.')
    ..addOption(
      'pack-length',
      defaultsTo: '$kDefaultPackLength',
      help: 'Pack length; must be a multiple of 4.',
    )
    ..addOption('pool-epoch', defaultsTo: '1')
    ..addOption(
      'target-per-continent',
      defaultsTo: '1',
      help: 'Accepted variants required per continent.',
    )
    ..addOption(
      'max-candidates-per-continent',
      defaultsTo: '16',
      help: 'Maximum candidate seeds generated per continent.',
    )
    ..addOption('manifest-version', defaultsTo: '1')
    ..addOption('manifest-min-version', defaultsTo: '1')
    ..addOption('manifest-issued-at', defaultsTo: '1767225600000')
    ..addOption('manifest-expires-at', defaultsTo: '1782777600000')
    ..addOption('trials', defaultsTo: '2', help: 'Simulation trials per pack.')
    ..addOption('opportunity-replicates', defaultsTo: '5')
    ..addOption('daily-decision-days', defaultsTo: '12')
    ..addOption('audit-seed', defaultsTo: 'lb:v1:sim-audit')
    ..addOption('content-manifest', help: 'Content latency manifest path.')
    ..addOption('history-pack-hashes', help: 'File with one history hash/line.')
    ..addOption('history-stats', help: 'JSON file with HistoryPoolStats.')
    ..addOption('baseline-file', help: 'JSON file with QualityBaseline.')
    ..addOption('seed-plan', help: 'JSON file written by a previous batch.')
    ..addFlag(
      'skip-duration-coverage',
      negatable: false,
      help:
          'Accept packs shorter than the 1800 s fastest-path coverage '
          '(fixtures and smoke runs only).',
    );
  final options = parser.parse(args);
  if (options.rest.isNotEmpty) {
    stderr.writeln('Unexpected arguments: ${options.rest.join(' ')}');
    exitCode = 64;
    return;
  }
  final outPath = options['out'] as String?;
  if (outPath == null) {
    stderr.writeln('--out <directory> is required');
    exitCode = 64;
    return;
  }
  try {
    final repoRoot = options['repo-root'] as String? ?? findRepoRoot();
    final fixture = loadContentLatencyFixture(
      repoRoot,
      path: options['content-manifest'] as String?,
    );
    final pool = loadPoolIndex(repoRoot);
    final target = int.parse(options['target-per-continent'] as String);
    final inputs = BatchInputs(
      sdkVersion: Platform.version,
      contentVersion: fixture.manifest.contentVersion,
      contentLatencyManifestSha256: fixture.fileSha256,
      generatorVersion: kGeneratorVersion,
      rulesetVersion: kRulesetVersion,
      seedPoolVersion: kSeedPoolVersion,
      poolEpoch: int.parse(options['pool-epoch'] as String),
      packLength: int.parse(options['pack-length'] as String),
      targetCountsPerContinent: <String, int>{
        for (final continent in kContinentCodes) continent: target,
      },
      maxCandidatesPerContinent: int.parse(
        options['max-candidates-per-continent'] as String,
      ),
      qualityBandwidthVersion: kQualityBandwidthVersion,
      simulationModelVersion: kSimulationModelVersion,
      manifestVersion: int.parse(options['manifest-version'] as String),
      manifestIssuedAt: int.parse(options['manifest-issued-at'] as String),
      manifestExpiresAt: int.parse(options['manifest-expires-at'] as String),
      manifestMinVersion: int.parse(options['manifest-min-version'] as String),
      historyPoolStats: _readHistoryStats(options['history-stats'] as String?),
      qualityBaselineOverride: _readBaseline(
        options['baseline-file'] as String?,
      ),
      historyPackHashes: _readHistoryHashes(
        options['history-pack-hashes'] as String?,
      ),
      enforceDurationCoverage: !(options['skip-duration-coverage'] as bool),
    );
    final BatchRandomSource random;
    final RecordingBatchRandomSource? recorder;
    final seedPlanPath = options['seed-plan'] as String?;
    if (seedPlanPath != null) {
      random = _readSeedPlan(seedPlanPath);
      recorder = null;
    } else {
      final secure = RecordingBatchRandomSource(SecureBatchRandomSource());
      random = secure;
      recorder = secure;
    }
    final report = runBatch(
      inputs: inputs,
      pool: pool,
      manifest: fixture.manifest,
      random: random,
      simulationConfig: SimulationConfig(
        trialsPerPack: int.parse(options['trials'] as String),
        opportunityReplicates: int.parse(
          options['opportunity-replicates'] as String,
        ),
        dailyDecisionDays: int.parse(options['daily-decision-days'] as String),
        auditSeed: options['audit-seed'] as String,
      ),
    );
    final outDir = Directory(outPath)..createSync(recursive: true);
    _writeJson(p.join(outDir.path, 'report.json'), <String, Object?>{
      ...report.toJson(),
      'environment': <String, Object?>{
        'dartVersion': Platform.version,
        'os': Platform.operatingSystem,
        'contentLatencyPath': p.posix.joinAll(
          p.split(p.relative(fixture.path, from: repoRoot)),
        ),
        'contentLatencyFileSha256': fixture.fileSha256,
      },
    });
    final packsDir = Directory(p.join(outDir.path, 'packs'))
      ..createSync(recursive: true);
    for (final variant in report.accepted) {
      File(p.join(packsDir.path, '${variant.packHash}.lbp1'))
          .writeAsBytesSync(variant.pack.encodeBytes(), flush: true);
    }
    File(p.join(outDir.path, 'pack_hashes.txt'))
        .writeAsStringSync('${report.packHashes.join('\n')}\n', flush: true);
    _writeJson(
      p.join(outDir.path, 'manifest.unsigned.json'),
      report.unsignedManifest,
    );
    _writeJson(
      p.join(outDir.path, 'seed_pool_dry_run.json'),
      report.seedPoolDryRun,
    );
    if (recorder != null) {
      _writeJson(
        p.join(outDir.path, 'seed_plan.json'),
        recorder.toSeedPlanJson(),
      );
    }
    stdout
      ..writeln('batch report written to ${outDir.path}')
      ..writeln('accepted packs: ${report.accepted.length}')
      ..writeln('rejected variants: ${report.rejections.length}')
      ..writeln('packLength: ${inputs.packLength}')
      ..writeln('baseline: ${report.qualityBaseline?.toJson() ?? 'none'}')
      ..writeln(
        'simulated fairness passed: ${report.simulation.fairness.passed} '
        '(precision=${report.simulation.fairness.precisionSufficient})',
      )
      ..writeln(
        'warnings: ${report.warnings.isEmpty ? 'none' : report.warnings}',
      )
      ..writeln('production D1 writes: none');
  } on Object catch (error) {
    stderr.writeln('::error::$error');
    exitCode = 1;
  }
}

void _writeJson(String path, Object? value) {
  const encoder = JsonEncoder.withIndent('  ');
  File(path).writeAsStringSync('${encoder.convert(value)}\n', flush: true);
}

HistoryPoolStats? _readHistoryStats(String? path) {
  if (path == null) {
    return null;
  }
  final decoded = jsonDecodeStrict(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('history-stats must be a JSON object');
  }
  return HistoryPoolStats.fromJson(decoded);
}

QualityBaseline? _readBaseline(String? path) {
  if (path == null) {
    return null;
  }
  final decoded = jsonDecodeStrict(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('baseline-file must be a JSON object');
  }
  return QualityBaseline.fromJson(decoded);
}

List<String> _readHistoryHashes(String? path) {
  if (path == null) {
    return const <String>[];
  }
  return <String>[
    for (final line in File(path).readAsLinesSync())
      if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.trim(),
  ];
}

ScriptedBatchRandomSource _readSeedPlan(String path) {
  final decoded = jsonDecodeStrict(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('seed plan must be a JSON object');
  }
  final seeds = decoded['questionSeeds'];
  final nonces = decoded['variantNonces'];
  final uint32s = decoded['uint32Values'];
  if (seeds is! List<Object?> ||
      nonces is! List<Object?> ||
      uint32s is! List<Object?>) {
    throw const FormatException('seed plan lists are missing');
  }
  return ScriptedBatchRandomSource(
    questionSeeds: seeds.map((value) => value! as int).toList(),
    variantNonces: nonces.map((value) => value! as String).toList(),
    uint32Values: uint32s.map((value) => value! as int).toList(),
  );
}
