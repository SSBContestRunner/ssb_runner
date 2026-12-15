import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Default number of randomized rerun rounds for changed tests.
const int defaultChangedTestRounds = 5;
const int defaultChangedTestShardSize = 30;

/// Pattern passed to git so root-level tests are included as well.
const String changedTestPathspec = ':(glob)test/**/*_test.dart';

/// Failure raised when git cannot produce a trustworthy changed-test list.
class ChangedTestsException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Selection result for the changed test files of one pull request.
class ChangedTestsSelection {
  const new({required this.baseRef, required this.files});

  final String baseRef;
  final List<String> files;

  bool get isEmpty => files.isEmpty;
}

/// Runs `git diff` and parses its NUL-separated output without a shell
/// pipeline, so a failing git command can never turn into an empty list.
ChangedTestsSelection selectChangedTests({
  required String repoRoot,
  required String baseRef,
}) {
  final trimmedBase = baseRef.trim();
  if (trimmedBase.isEmpty) {
    throw const ChangedTestsException('Base ref is empty');
  }

  final verify = Process.runSync('git', <String>[
    'rev-parse',
    '--verify',
    '--quiet',
    '$trimmedBase^{commit}',
  ], workingDirectory: repoRoot);
  if (verify.exitCode != 0) {
    throw ChangedTestsException(
      'Base commit $trimmedBase is not available in the checkout: '
      '${(verify.stderr as String).trim()}',
    );
  }

  final diff = Process.runSync(
    'git',
    <String>[
      'diff',
      '--name-only',
      '-z',
      '--diff-filter=AMR',
      trimmedBase,
      'HEAD',
      '--',
      changedTestPathspec,
    ],
    workingDirectory: repoRoot,
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  if (diff.exitCode != 0) {
    final stderrBytes = diff.stderr as List<int>;
    throw ChangedTestsException(
      'git diff failed with exit code ${diff.exitCode}: '
      '${utf8.decode(stderrBytes, allowMalformed: true).trim()}',
    );
  }
  final stdoutBytes = diff.stdout as List<int>;
  final decoded = utf8.decode(stdoutBytes, allowMalformed: false);
  final files = <String>{
    for (final entry in decoded.split('\u0000'))
      if (entry.trim().isNotEmpty) entry,
  }.toList()..sort();
  for (final path in files) {
    if (!path.startsWith('test/') || !path.endsWith('_test.dart')) {
      throw ChangedTestsException(
        'Changed-test query returned an unexpected path: $path',
      );
    }
    if (path.contains('\n') || path.contains('\r')) {
      throw ChangedTestsException(
        'Changed-test path contains a line break: $path',
      );
    }
  }
  return ChangedTestsSelection(baseRef: trimmedBase, files: files);
}

/// Outcome of one process invocation used by the rerun runner.
class CommandOutcome {
  const new({
    required this.exitCode,
    required this.output,
    required this.seed,
    required this.durationMs,
  });

  final int exitCode;
  final String output;
  final String? seed;
  final int durationMs;

  bool get passed => exitCode == 0;
}

/// Signature of the process runner, injectable for unit tests.
typedef TestProcessRunner = Future<CommandOutcome> Function(
  List<String> arguments,
);

/// One shard execution of a round.
class ShardRun {
  const new({
    required this.shard,
    required this.files,
    required this.exitCode,
    required this.seed,
    required this.durationMs,
  });

  final int shard;
  final List<String> files;
  final int exitCode;
  final String? seed;
  final int durationMs;

  bool get passed => exitCode == 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'shard': shard,
    'files': files,
    'exit_code': exitCode,
    'seed': seed,
    'duration_ms': durationMs,
  };
}

/// One randomized rerun round across all shards.
class RoundRun {
  const new({required this.round, required this.shards});

  final int round;
  final List<ShardRun> shards;

  bool get passed => shards.every((shard) => shard.passed);

  List<String> get seeds => <String>[
    for (final shard in shards)
      if (shard.seed != null) shard.seed!,
  ];

  Map<String, Object?> toJson() => <String, Object?>{
    'round': round,
    'passed': passed,
    'shards': <Map<String, Object?>>[
      for (final shard in shards) shard.toJson(),
    ],
  };
}

/// Full result of the changed-test flake rerun stage.
class ChangedTestRunResult {
  const new({
    required this.status,
    required this.passed,
    required this.baseRef,
    required this.files,
    required this.shards,
    required this.parallelism,
    required this.roundsRequested,
    required this.rounds,
    this.error,
  });

  final String status;
  final bool passed;
  final String baseRef;
  final List<String> files;
  final int shards;
  final int parallelism;
  final int roundsRequested;
  final List<RoundRun> rounds;
  final String? error;

  int get roundsCompleted => rounds.length;

  Map<String, Object?> toJson() => <String, Object?>{
    'status': status,
    'passed': passed,
    'base_ref': baseRef,
    'file_count': files.length,
    'files': files,
    'shard_count': shards,
    'parallelism': parallelism,
    'rounds_requested': roundsRequested,
    'rounds_completed': roundsCompleted,
    'rounds': <Map<String, Object?>>[
      for (final round in rounds) round.toJson(),
    ],
    if (error != null) 'error': error,
  };
}

/// Orchestrates the changed-test reruns with bounded shard concurrency.
class ChangedTestsRunner {
  const new({
    required this.repoRoot,
    required this.baseRef,
    required this.outputPath,
    this.rounds = defaultChangedTestRounds,
    this.shardSize = defaultChangedTestShardSize,
    this.parallelism,
    this.processRunner,
    this.flutterExecutable = 'flutter',
  });

  final String repoRoot;
  final String baseRef;
  final String outputPath;
  final int rounds;
  final int shardSize;
  final int? parallelism;
  final TestProcessRunner? processRunner;
  final String flutterExecutable;

  Future<ChangedTestRunResult> run() async {
    if (rounds <= 0) {
      throw ArgumentError.value(rounds, 'rounds', 'Must be positive');
    }
    if (shardSize <= 0) {
      throw ArgumentError.value(shardSize, 'shardSize', 'Must be positive');
    }

    final ChangedTestsSelection selection;
    try {
      selection = selectChangedTests(repoRoot: repoRoot, baseRef: baseRef);
    } on ChangedTestsException catch (error) {
      final result = ChangedTestRunResult(
        status: 'selection_failed',
        passed: false,
        baseRef: baseRef,
        files: const <String>[],
        shards: 0,
        parallelism: 0,
        roundsRequested: rounds,
        rounds: const <RoundRun>[],
        error: error.message,
      );
      _writeResult(result);
      return result;
    }

    if (selection.files.isEmpty) {
      final result = ChangedTestRunResult(
        status: 'no_changed_tests',
        passed: true,
        baseRef: selection.baseRef,
        files: const <String>[],
        shards: 0,
        parallelism: 0,
        roundsRequested: rounds,
        rounds: const <RoundRun>[],
      );
      _writeResult(result);
      return result;
    }

    final shardChunks = <List<String>>[];
    for (var index = 0; index < selection.files.length; index += shardSize) {
      final end = index + shardSize > selection.files.length
          ? selection.files.length
          : index + shardSize;
      shardChunks.add(selection.files.sublist(index, end));
    }
    final requestedParallelism = parallelism ?? Platform.numberOfProcessors;
    final activeParallelism = requestedParallelism.clamp(1, shardChunks.length);
    final runner = processRunner ?? _runFlutterTest;
    final roundResults = <RoundRun>[];
    var sawError = false;

    for (var round = 1; round <= rounds; round++) {
      final shards = List<ShardRun?>.filled(shardChunks.length, null);
      var nextShard = 0;
      Future<void> worker() async {
        while (true) {
          final shardIndex = nextShard++;
          if (shardIndex >= shardChunks.length) {
            return;
          }
          final files = shardChunks[shardIndex];
          final arguments = <String>[
            'test',
            '--no-pub',
            '--test-randomize-ordering-seed',
            'random',
            ...files,
          ];
          CommandOutcome outcome;
          try {
            outcome = await runner(arguments);
          } on Object catch (error) {
            sawError = true;
            stdout.writeln('Changed-test shard failed to start: $error');
            outcome = CommandOutcome(
              exitCode: 1,
              output: '$error',
              seed: null,
              durationMs: 0,
            );
          }
          shards[shardIndex] = ShardRun(
            shard: shardIndex + 1,
            files: files,
            exitCode: outcome.exitCode,
            seed: outcome.seed,
            durationMs: outcome.durationMs,
          );
        }
      }

      await Future.wait(<Future<void>>[
        for (
          var workerIndex = 0;
          workerIndex < activeParallelism;
          workerIndex++
        )
          worker(),
      ]);
      final completed = shards.whereType<ShardRun>().toList();
      roundResults.add(RoundRun(round: round, shards: completed));
      if (!completed.every((shard) => shard.passed)) {
        final seeds = roundResults.last.seeds;
        stdout.writeln(
          'Changed-test round $round failed with seed '
          '${seeds.isEmpty ? 'unknown' : seeds.join(', ')}; stopping '
          'remaining rounds so the failure is reported explicitly.',
        );
        break;
      }
    }

    final allRoundsExecuted = roundResults.length == rounds;
    final allPassed =
        allRoundsExecuted &&
        !sawError &&
        roundResults.every((round) => round.passed);
    String? error;
    final failedRounds = <int>[
      for (final round in roundResults)
        if (!round.passed) round.round,
    ];
    if (failedRounds.isNotEmpty) {
      final failedSeeds = <String>[
        for (final round in roundResults)
          if (!round.passed) ...round.seeds,
      ];
      error =
          'Failed round(s) ${failedRounds.join(', ')} '
          '(seeds: ${failedSeeds.isEmpty ? 'unknown' : failedSeeds.join(', ')}) '
          'after ${roundResults.length}/$rounds rounds';
    } else if (!allRoundsExecuted) {
      error = 'Only ${roundResults.length} of $rounds rounds were executed';
    }
    final result = ChangedTestRunResult(
      status: allPassed ? 'passed' : 'failed',
      passed: allPassed,
      baseRef: selection.baseRef,
      files: selection.files,
      shards: shardChunks.length,
      parallelism: activeParallelism,
      roundsRequested: rounds,
      rounds: roundResults,
      error: error,
    );
    _writeResult(result);
    return result;
  }

  Future<CommandOutcome> _runFlutterTest(List<String> arguments) async {
    final stopwatch = Stopwatch()..start();
    final process = await Process.start(
      flutterExecutable,
      arguments,
      workingDirectory: repoRoot,
    );
    final output = StringBuffer();
    Future<void> collect(Stream<List<int>> stream, IOSink sink) async {
      await for (final chunk in stream.transform(utf8.decoder)) {
        output.write(chunk);
        sink.write(chunk);
      }
    }

    final stdoutDone = collect(process.stdout, stdout);
    final stderrDone = collect(process.stderr, stderr);
    final exitCode = await process.exitCode;
    await Future.wait(<Future<void>>[stdoutDone, stderrDone]);
    stopwatch.stop();
    final combined = output.toString();
    final seedMatches = RegExp(r'--test-randomize-ordering-seed[= ](\d+)')
        .allMatches(combined);
    final seed = seedMatches.isEmpty
        ? null
        : seedMatches.map((match) => match.group(1)!).last;
    return CommandOutcome(
      exitCode: exitCode,
      output: combined,
      seed: seed,
      durationMs: stopwatch.elapsedMilliseconds,
    );
  }

  void _writeResult(ChangedTestRunResult result) {
    final file = File(outputPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(result.toJson())}\n',
    );
    final summary = renderChangedTestsSummary(result);
    final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
    if (stepSummary != null && stepSummary.isNotEmpty) {
      File(stepSummary).writeAsStringSync('\n$summary', mode: FileMode.append);
    }
    stdout.write(summary);
  }
}

/// Markdown summary appended to the job summary and printed to the log.
String renderChangedTestsSummary(ChangedTestRunResult result) {
  final buffer = StringBuffer()
    ..writeln('### Changed test flake reruns')
    ..writeln()
    ..writeln('- Status: **${result.status}**')
    ..writeln('- Base SHA: `${result.baseRef.isEmpty ? '–' : result.baseRef}`')
    ..writeln('- Changed test files: ${result.files.length}')
    ..writeln('- Shards: ${result.shards}')
    ..writeln('- Rounds: ${result.roundsCompleted}/${result.roundsRequested}')
    ..writeln();
  if (result.files.isEmpty) {
    buffer.writeln(
      result.status == 'no_changed_tests'
          ? 'No changed test files; no flake reruns were needed.'
          : 'Changed test selection failed; no flake reruns were executed.',
    );
    if (result.error != null) {
      buffer
        ..writeln()
        ..writeln('**Error:** ${result.error}');
    }
    buffer.writeln();
    return buffer.toString();
  }
  if (result.rounds.isNotEmpty) {
    buffer
      ..writeln('| Round | Result | Seeds |')
      ..writeln('| ---: | :--- | :--- |');
    for (final round in result.rounds) {
      final seeds = round.seeds.isEmpty
          ? '–'
          : round.seeds.map((seed) => '`$seed`').join(', ');
      buffer.writeln(
        '| ${round.round} | ${round.passed ? 'pass' : '**fail**'} | $seeds |',
      );
    }
  }
  if (result.error != null) {
    buffer
      ..writeln()
      ..writeln('**Error:** ${result.error}');
  }
  buffer.writeln();
  return buffer.toString();
}
