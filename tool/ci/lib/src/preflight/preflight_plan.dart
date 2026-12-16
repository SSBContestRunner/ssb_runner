import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/preflight/change_set.dart';
import 'package:ssb_ci/src/preflight/toolchain.dart';
import 'package:ssb_ci/src/tool_packages.dart';

/// One command the preflight runner executes sequentially.
class PlannedStep {
  const new({
    required this.label,
    required this.command,
    required this.arguments,
    required this.workingDirectory,
  });

  final String label;
  final ToolCommand command;
  final List<String> arguments;
  final String workingDirectory;

  String get displayCommand =>
      '${command.displayName} ${arguments.join(' ')}'.trim();
}

/// The fast-check plan plus informational notes for skipped optional tools.
class FastPlan {
  const new({required this.steps, required this.notes});

  final List<PlannedStep> steps;
  final List<String> notes;
}

/// Builds the fast preflight steps for [changes].
///
/// Staged mode formats only the staged Dart files; every other mode runs the
/// full `lib test tool` formatter. Analyze, static checks and optional linters
/// are selected from the changed paths so a docs-only commit never reaches
/// this planner.
FastPlan buildFastPlan({
  required String repoRoot,
  required ChangeSet changes,
  required bool staged,
  required String? baseRef,
  required Toolchain toolchain,
  required CommandLocator locator,
  required String reportDir,
}) {
  final steps = <PlannedStep>[];
  final notes = <String>[];

  if (staged) {
    final targets = _stagedDartTargets(repoRoot, changes.paths);
    if (targets.isEmpty) {
      notes.add(
        'No staged Dart files under lib/, test/ or tool/; skipping format.',
      );
    } else {
      steps.add(
        PlannedStep(
          label: 'dart format (staged files)',
          command: toolchain.dart,
          arguments: <String>[
            'format',
            '--output=none',
            '--set-exit-if-changed',
            ...targets,
          ],
          workingDirectory: repoRoot,
        ),
      );
    }
  } else {
    steps.add(
      PlannedStep(
        label: 'dart format',
        command: toolchain.dart,
        arguments: const <String>[
          'format',
          '--output=none',
          '--set-exit-if-changed',
          'lib',
          'test',
          'tool',
        ],
        workingDirectory: repoRoot,
      ),
    );
  }

  if (changes.isEmpty || changes.touchesApp) {
    steps.add(
      PlannedStep(
        label: 'flutter analyze',
        command: toolchain.flutter,
        arguments: const <String>[
          'analyze',
          '--fatal-infos',
          '--fatal-warnings',
        ],
        workingDirectory: repoRoot,
      ),
    );
  }

  final packages = discoverToolPackages(repoRoot);
  final affectedPackages = changes.isEmpty
      ? packages
      : packages
            .where(
              (package) => changes.paths.any(
                (path) => path == package || path.startsWith('$package/'),
              ),
            )
            .toList();
  for (final package in affectedPackages) {
    final packageDir = p.join(repoRoot, package);
    final packageConfig = File(
      p.join(packageDir, '.dart_tool', 'package_config.json'),
    );
    if (!packageConfig.existsSync()) {
      steps.add(
        PlannedStep(
          label: 'dart pub get ($package)',
          command: toolchain.dart,
          arguments: const <String>['pub', 'get'],
          workingDirectory: packageDir,
        ),
      );
    }
    steps.add(
      PlannedStep(
        label: 'dart analyze ($package)',
        command: toolchain.dart,
        arguments: const <String>[
          'analyze',
          '--fatal-infos',
          '--fatal-warnings',
        ],
        workingDirectory: packageDir,
      ),
    );
  }

  if (changes.isEmpty || changes.touchesCheckedRoots) {
    final args = <String>[
      'run',
      'bin/static_checks.dart',
      '--repo',
      '../..',
      '--report-dir',
      reportDir,
    ];
    if (baseRef != null && baseRef.isNotEmpty) {
      args.addAll(<String>['--base-ref', baseRef]);
    }
    steps.add(
      PlannedStep(
        label: 'static_checks',
        command: toolchain.dart,
        arguments: args,
        workingDirectory: p.join(repoRoot, 'tool', 'ci'),
      ),
    );
  }

  if (changes.touchesGithub) {
    final actionlint = locator.which('actionlint');
    if (actionlint == null) {
      notes.add('actionlint is not installed; skipped workflow lint.');
    } else {
      steps.add(
        PlannedStep(
          label: 'actionlint',
          command: ToolCommand(executable: actionlint),
          arguments: const <String>['-color'],
          workingDirectory: repoRoot,
        ),
      );
    }
  }

  if (changes.touchesCloudflare) {
    final npm = locator.which('npm');
    final cloudflareDir = p.join(repoRoot, 'deploy', 'cloudflare');
    if (npm == null) {
      notes.add('npm is not installed; skipped Cloudflare checks.');
    } else if (!Directory(p.join(cloudflareDir, 'node_modules')).existsSync()) {
      notes.add(
        'deploy/cloudflare/node_modules is missing; skipped Cloudflare checks. '
        'Run `npm ci` in deploy/cloudflare.',
      );
    } else {
      final command = ToolCommand(executable: npm);
      steps
        ..add(
          PlannedStep(
            label: 'Cloudflare share-i18n check',
            command: command,
            arguments: const <String>['run', 'check:share-i18n'],
            workingDirectory: cloudflareDir,
          ),
        )
        ..add(
          PlannedStep(
            label: 'Cloudflare typecheck',
            command: command,
            arguments: const <String>['run', 'typecheck'],
            workingDirectory: cloudflareDir,
          ),
        )
        ..add(
          PlannedStep(
            label: 'Cloudflare lint',
            command: command,
            arguments: const <String>['run', 'lint'],
            workingDirectory: cloudflareDir,
          ),
        );
    }
  }

  if (changes.touchesPython) {
    final ruff = locator.which('ruff');
    if (ruff == null) {
      notes.add('ruff is not installed; skipped Python lint.');
    } else {
      final command = ToolCommand(executable: ruff);
      steps
        ..add(
          PlannedStep(
            label: 'ruff check',
            command: command,
            arguments: const <String>['check', 'tool'],
            workingDirectory: repoRoot,
          ),
        )
        ..add(
          PlannedStep(
            label: 'ruff format --check',
            command: command,
            arguments: const <String>['format', '--check', 'tool'],
            workingDirectory: repoRoot,
          ),
        );
    }
  }

  return FastPlan(steps: steps, notes: notes);
}

List<String> _stagedDartTargets(String repoRoot, Set<String> paths) {
  final targets = <String>[
    for (final path in paths)
      if ((path.startsWith('lib/') ||
              path.startsWith('test/') ||
              path.startsWith('tool/')) &&
          path.endsWith('.dart') &&
          File(p.join(repoRoot, path)).existsSync())
        path,
  ]..sort();
  return targets;
}
