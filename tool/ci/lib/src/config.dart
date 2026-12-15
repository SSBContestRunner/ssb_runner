import 'package:glob/glob.dart';
import 'package:yaml/yaml.dart';

/// One structured coverage exclusion. Requiring a category and a reason stops
/// a line-coverage miss from being silenced with a bare glob
/// (docs/design/quality_gates_strict.md §6).
class ExclusionRule {
  const new({
    required this.pattern,
    required this.category,
    required this.reason,
  });

  static const categories = <String>{
    'generated',
    'platform_unreachable',
    'compile_time_dsl',
    'pure_declarations',
  };

  final String pattern;
  final String category;
  final String reason;

  Glob get glob => Glob(pattern);
}

/// Dimension 1 of the gate: how much of the PR's own new executable code is
/// covered.
class DiffThreshold {
  const new({required this.minPercent, required this.minChangedLines});

  final double minPercent;
  final int minChangedLines;
}

/// PR-added files must be fully covered.
class NewFilesThreshold {
  const new({required this.minPercent});

  final double minPercent;
}

/// Conditional branches must stay above the floor.
class BranchThreshold {
  const new({required this.minPercent});

  final double minPercent;
}

/// Dimension 2 of the gate: the floor of one directory tree.
class DirectoryThreshold {
  const new({required this.path, required this.minPercent});

  final String path;
  final double minPercent;
}

/// Dimension 3 of the gate: the repository-wide ratchet floor.
class TotalThreshold {
  const new({required this.minPercent});

  final double minPercent;
}

/// `tool/ci/coverage_thresholds.yaml`, the single source of truth shared by CI
/// and local runs (docs/design/quality_gates_strict.md §6).
class CoverageThresholds {
  const new({
    required this.mode,
    required this.exclusions,
    required this.diff,
    required this.newFiles,
    required this.branch,
    required this.directories,
    required this.total,
  });

  factory parse(YamlMap yaml) {
    final mode = (yaml['mode'] as String?) ?? 'report_only';
    if (mode != 'report_only' && mode != 'enforce') {
      throw FormatException(
        'Unknown coverage mode "$mode" (expected report_only or enforce).',
      );
    }

    final exclude = (yaml['exclude'] as YamlList?) ?? YamlList();
    final exclusions = <ExclusionRule>[
      for (final entry in exclude)
        if (entry is YamlMap)
          ExclusionRule(
            pattern: _requiredString(entry, 'pattern', 'exclude'),
            category: _requiredString(entry, 'category', 'exclude'),
            reason: _requiredString(entry, 'reason', 'exclude'),
          )
        else
          throw FormatException(
            'Coverage under `coverage_thresholds.yaml` is documented, so '
            '`exclude` now requires `pattern`, `category` and `reason`; got '
            '`$entry`.',
          ),
    ];
    for (final rule in exclusions) {
      if (!ExclusionRule.categories.contains(rule.category)) {
        throw FormatException(
          'Unknown coverage exclude category `${rule.category}` for '
          '`${rule.pattern}` (expected one of '
          '${ExclusionRule.categories.join(', ')}).',
        );
      }
    }

    final diff = yaml['diff'] as YamlMap?;
    final newFiles = yaml['new_files'] as YamlMap?;
    final branch = yaml['branch'] as YamlMap?;
    final directories = (yaml['directories'] as YamlList?) ?? YamlList();
    final total = yaml['total'] as YamlMap?;

    return CoverageThresholds(
      mode: mode,
      exclusions: exclusions,
      diff: DiffThreshold(
        minPercent: _toDouble(diff?['min_percent']) ?? 0,
        minChangedLines: (diff?['min_changed_lines'] as num?)?.toInt() ?? 0,
      ),
      newFiles: NewFilesThreshold(
        minPercent: _toDouble(newFiles?['min_percent']) ?? 0,
      ),
      branch: BranchThreshold(
        minPercent: _toDouble(branch?['min_percent']) ?? 0,
      ),
      directories: [
        for (final entry in directories.cast<YamlMap>())
          DirectoryThreshold(
            path: entry['path'] as String,
            minPercent: _toDouble(entry['min_percent']) ?? 0,
          ),
      ],
      total: TotalThreshold(minPercent: _toDouble(total?['min_percent']) ?? 0),
    );
  }

  final String mode;
  final List<ExclusionRule> exclusions;
  final DiffThreshold diff;
  final NewFilesThreshold newFiles;
  final BranchThreshold branch;
  final List<DirectoryThreshold> directories;
  final TotalThreshold total;

  bool get enforce => mode == 'enforce';

  List<String> get excludePatterns => [
    for (final rule in exclusions) rule.pattern,
  ];

  List<Glob> get excludeGlobs => [for (final rule in exclusions) rule.glob];
}

String _requiredString(YamlMap map, String key, String section) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException(
      '`$section` entry is missing a non-empty `$key`: `$map`.',
    );
  }
  return value;
}

double? _toDouble(Object? value) => (value as num?)?.toDouble();
