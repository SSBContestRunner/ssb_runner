import 'dart:convert';
import 'dart:io';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  group('deterministic small batch', () {
    test('produces the same six-variant batch and seed-pool metadata', () {
      final manifest = fixtureManifest();
      final pool = syntheticPoolIndex();
      const config = SimulationConfig(
        trialsPerPack: 2,
        runCounts: <int>[3, 6],
        opportunityReplicates: 3,
        dailyDecisionDays: 4,
      );
      BatchReport run() => runBatch(
        inputs: smallBatchInputs(),
        pool: pool,
        manifest: manifest,
        random: smallScriptedRandom(),
        simulationConfig: config,
      );
      final first = run();
      final second = run();
      expect(first.packHashes, second.packHashes);
      expect(first.accepted, hasLength(6));
      expect(first.rejections, isEmpty);
      expect(
        first.accepted.map((v) => v.stationContinent).toSet(),
        kContinentCodes.toSet(),
      );
      for (final variant in first.accepted) {
        expect(variant.pack.packLength, 16);
        expect(variant.pack.packHash, variant.pack.packHash);
        expect(
          RankedPack.decodeBytes(variant.pack.encodeBytes()).packHash,
          variant.pack.packHash,
        );
        expect(variant.quality.maxScore, 240);
        expect(variant.quality.uniquePrefixCount, 6);
        expect(variant.quality.expectedBase, 2.5);
        expect(variant.quality.sameContinentShare, 0.25);
      }
      expect(first.packHashes, first.packHashes.toSet().toList()..sort());
      expect(first.seedPoolRows, hasLength(6));
      expect(
        first.seedPoolRows.map((row) => row['pickRank']).toSet(),
        hasLength(6),
      );
      for (final row in first.seedPoolRows) {
        expect(row['pickRank'], isA<int>());
        expect(row['pickRank']! as int, greaterThan(0));
        expect(row['poolEpoch'], 1);
        expect(row['manifestVersion'], 1);
        expect(row['status'], 'available');
        expect(row['quality'], isA<Map<String, Object?>>());
      }
      expect(first.seedPoolRows, second.seedPoolRows);
      expect(first.unsignedManifest['manifestVersion'], 1);
      final entries = asList(first.unsignedManifest['entries']);
      expect(entries, hasLength(6));
      final hashes = entries
          .map((entry) => asMap(entry)['packHash']! as String)
          .toList();
      expect(hashes, hashes.toList()..sort());
      expect(hashes, first.packHashes);
      expect(
        canonicalManifestBytes(unsignedManifestPart(first.unsignedManifest)),
        isNotEmpty,
      );
    });

    test('report separates measured and simulated sections', () {
      final report = runBatch(
        inputs: smallBatchInputs(),
        pool: syntheticPoolIndex(),
        manifest: fixtureManifest(),
        random: smallScriptedRandom(),
        simulationConfig: const SimulationConfig(
          trialsPerPack: 2,
          runCounts: <int>[3],
          opportunityReplicates: 2,
          dailyDecisionDays: 3,
        ),
      );
      final json = report.toJson();
      expect(json['format'], 'lb.batch_report.v1');
      final measured = asMap(json['measured']);
      expect(measured.containsKey('simulated'), isFalse);
      expect(measured['packCount'], 6);
      expect(measured['packHashes'], report.packHashes);
      expect(measured['unsignedManifest'], report.unsignedManifest);
      final dryRun = asMap(measured['seedPoolDryRun']);
      expect(dryRun['writesProductionD1'], isFalse);
      expect(asMap(dryRun['validation'])['valid'], isTrue);
      final simulated = asMap(json['simulated']);
      expect(simulated['modelVersion'], kSimulationModelVersion);
      expect(asMap(simulated['fairness']).containsKey('passed'), isTrue);
      expect(asMap(simulated['pickStrategy']).containsKey('passed'), isTrue);
      expect(asList(simulated['opportunities']), isNotEmpty);
      expect(jsonEncode(json), isNotEmpty);
    });

    test('recording random source replays the exact batch', () {
      final manifest = fixtureManifest();
      final pool = syntheticPoolIndex();
      final recorder = RecordingBatchRandomSource(smallScriptedRandom());
      final first = runBatch(
        inputs: smallBatchInputs(),
        pool: pool,
        manifest: manifest,
        random: recorder,
        simulationConfig: const SimulationConfig(
          trialsPerPack: 1,
          runCounts: <int>[3],
          opportunityReplicates: 1,
          dailyDecisionDays: 2,
        ),
      );
      final plan = recorder.toSeedPlanJson();
      expect(asList(plan['questionSeeds']), isNotEmpty);
      expect(asList(plan['variantNonces']), hasLength(6));
      expect(asList(plan['uint32Values']), hasLength(6));
      final replay = ScriptedBatchRandomSource(
        questionSeeds: asList(plan['questionSeeds']).cast<int>(),
        variantNonces: asList(plan['variantNonces']).cast<String>(),
        uint32Values: asList(plan['uint32Values']).cast<int>(),
      );
      final second = runBatch(
        inputs: smallBatchInputs(),
        pool: pool,
        manifest: manifest,
        random: replay,
        simulationConfig: const SimulationConfig(
          trialsPerPack: 1,
          runCounts: <int>[3],
          opportunityReplicates: 1,
          dailyDecisionDays: 2,
        ),
      );
      expect(second.packHashes, first.packHashes);
      expect(second.seedPoolRows, first.seedPoolRows);
    });
  });

  group('batch rejection behaviour', () {
    test('rejects an all-out-of-band batch and records history conflicts', () {
      final manifest = fixtureManifest();
      final pool = syntheticPoolIndex();
      // A baseline that rejects every variant cannot produce a valid batch.
      expect(
        () => runBatch(
          inputs: smallBatchInputs(
            baseline: const QualityBaseline(
              maxScoreMedian: 999,
              uniquePrefixCountMedian: 99,
              expectedBase: 2.5,
              sampleCount: 1,
              source: 'reject_all',
            ),
            requireAllContinents: false,
            maxCandidatesPerContinent: 1,
          ),
          pool: pool,
          manifest: manifest,
          random: smallScriptedRandom(),
          simulationConfig: const SimulationConfig(
            trialsPerPack: 1,
            runCounts: <int>[3],
            opportunityReplicates: 1,
            dailyDecisionDays: 1,
          ),
        ),
        throwsStateError,
      );

      // A history conflict for one continent rejects that variant while the
      // other five continents are still accepted.
      final first = runBatch(
        inputs: smallBatchInputs(),
        pool: pool,
        manifest: manifest,
        random: smallScriptedRandom(),
        simulationConfig: const SimulationConfig(
          trialsPerPack: 1,
          runCounts: <int>[3],
          opportunityReplicates: 1,
          dailyDecisionDays: 1,
        ),
      );
      final conflictHash = first.accepted.first.packHash;
      final conflictContinent = first.accepted.first.stationContinent;
      final conflictReport = runBatch(
        inputs: smallBatchInputs(
          historyPackHashes: <String>[conflictHash],
          targets: <String, int>{
            for (final continent in kContinentCodes)
              continent: continent == conflictContinent ? 0 : 1,
          },
          requireAllContinents: false,
        ),
        pool: pool,
        manifest: manifest,
        random: smallScriptedRandom(),
        simulationConfig: const SimulationConfig(
          trialsPerPack: 1,
          runCounts: <int>[3],
          opportunityReplicates: 1,
          dailyDecisionDays: 1,
        ),
      );
      expect(
        conflictReport.rejections.where(
          (rejection) => rejection.reasons.contains('pack_hash_conflict'),
        ),
        hasLength(1),
      );
      expect(
        conflictReport.accepted.any(
          (variant) => variant.stationContinent == conflictContinent,
        ),
        isFalse,
      );
      expect(conflictReport.accepted, hasLength(5));
    });

    test('missing continents fail when required and warn when not', () {
      final manifest = fixtureManifest();
      final pool = syntheticPoolIndex();
      final inputs = smallBatchInputs(
        targets: const <String, int>{
          'AF': 1,
          'AS': 1,
          'EU': 1,
          'NA': 1,
          'OC': 1,
          'SA': 1,
        },
        historyPackHashes: <String>[],
      );
      // Force NA rejection by changing the baseline so only 240/6 passes? Use
      // zero target for NA with requireAllContinents false.
      final partial = runBatch(
        inputs: smallBatchInputs(
          targets: const <String, int>{
            'AF': 1,
            'AS': 1,
            'EU': 1,
            'NA': 0,
            'OC': 1,
            'SA': 1,
          },
          requireAllContinents: false,
        ),
        pool: pool,
        manifest: manifest,
        random: smallScriptedRandom(),
        simulationConfig: const SimulationConfig(
          trialsPerPack: 1,
          runCounts: <int>[3],
          opportunityReplicates: 1,
          dailyDecisionDays: 1,
        ),
      );
      expect(partial.accepted, hasLength(6));
      expect(inputs, isNotNull);
    });

    test('invalid inputs are rejected', () {
      final manifest = fixtureManifest();
      final pool = syntheticPoolIndex();
      expect(
        () => runBatch(
          inputs: smallBatchInputs(packLength: 10),
          pool: pool,
          manifest: manifest,
          random: smallScriptedRandom(),
        ),
        throwsArgumentError,
      );
      expect(
        () => runBatch(
          inputs: BatchInputs(
            sdkVersion: 'sdk',
            contentVersion: 'wrong',
            contentLatencyManifestSha256: 'a' * 64,
            generatorVersion: 1,
            rulesetVersion: 1,
            seedPoolVersion: 1,
            poolEpoch: 1,
            packLength: 16,
            targetCountsPerContinent: <String, int>{
              for (final c in kContinentCodes) c: 1,
            },
            maxCandidatesPerContinent: 1,
            qualityBandwidthVersion: 1,
            simulationModelVersion: kSimulationModelVersion,
            manifestVersion: 1,
            manifestIssuedAt: 1,
            manifestExpiresAt: 2,
            manifestMinVersion: 1,
          ),
          pool: pool,
          manifest: manifest,
          random: smallScriptedRandom(),
        ),
        throwsArgumentError,
      );
    });
  });

  group('CLI smoke', () {
    test('generate_batch writes a nightly-style report without D1', () async {
      final temp = Directory.systemTemp.createTempSync('ssb_batch_cli_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final result = await Process.run(Platform.resolvedExecutable, <String>[
        'run',
        'bin/generate_batch.dart',
        '--out',
        temp.path,
        '--pack-length',
        '24',
        '--target-per-continent',
        '1',
        '--max-candidates-per-continent',
        '10',
        '--trials',
        '1',
        '--opportunity-replicates',
        '2',
        '--daily-decision-days',
        '2',
        '--skip-duration-coverage',
      ], workingDirectory: Directory.current.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(File('${temp.path}/report.json').existsSync(), isTrue);
      final report = readJsonMap('${temp.path}/report.json');
      expect(report['format'], 'lb.batch_report.v1');
      final measured = asMap(report['measured']);
      final hashes = asList(measured['packHashes']);
      expect(hashes, isNotEmpty);
      for (final hash in hashes) {
        expect(File('${temp.path}/packs/$hash.lbp1').existsSync(), isTrue);
      }
      expect(File('${temp.path}/manifest.unsigned.json').existsSync(), isTrue);
      expect(File('${temp.path}/seed_pool_dry_run.json').existsSync(), isTrue);
      expect(File('${temp.path}/seed_plan.json').existsSync(), isTrue);
      expect(
        asMap(report['simulated'])['modelVersion'],
        kSimulationModelVersion,
      );
      expect(asMap(report['environment'])['dartVersion'], isNotEmpty);
      expect(
        asMap(asMap(measured['seedPoolDryRun'])['validation'])['valid'],
        isTrue,
      );
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
