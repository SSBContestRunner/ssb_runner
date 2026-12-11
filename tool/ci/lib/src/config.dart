import 'package:glob/glob.dart';
import 'package:yaml/yaml.dart';

/// Dimension 1 of the gate: how much of the PR's own new executable code is
/// covered.
class DiffThreshold {
  const DiffThreshold({
    required this.minPercent,
    required this.minChangedLines,
  });

  final double minPercent;
  final int minChangedLines;
}

/// Dimension 2 of the gate: the floor of one directory tree.
class DirectoryThreshold {
  const DirectoryThreshold({required this.path, required this.minPercent});

  final String path;
  final double minPercent;
}

/// Dimension 3 of the gate: the repository-wide floor and ratchet allowance.
class TotalThreshold {
  const TotalThreshold({
    required this.minPercent,
    required this.maxDropPercent,
  });

  final double minPercent;
  final double maxDropPercent;
}

/// `tool/ci/coverage_thresholds.yaml`, the single source of truth shared by CI
/// and local runs (docs/design/ci_coverage_and_static_analysis_design.md §3.3).
class CoverageThresholds {
  const CoverageThresholds({
    required this.mode,
    required this.excludePatterns,
    required this.diff,
    required this.directories,
    required this.total,
  });

  factory CoverageThresholds.parse(YamlMap yaml) {
    final mode = (yaml['mode'] as String?) ?? 'report_only';
    if (mode != 'report_only' && mode != 'enforce') {
      throw FormatException(
        'Unknown coverage mode "$mode" (expected report_only or enforce).',
      );
    }

    final exclude = (yaml['exclude'] as YamlList?) ?? YamlList();
    final diff = yaml['diff'] as YamlMap?;
    final directories = (yaml['directories'] as YamlList?) ?? YamlList();
    final total = yaml['total'] as YamlMap?;

    return CoverageThresholds(
      mode: mode,
      excludePatterns: [for (final pattern in exclude) pattern as String],
      diff: DiffThreshold(
        minPercent: _toDouble(diff?['min_percent']) ?? 0,
        minChangedLines: (diff?['min_changed_lines'] as num?)?.toInt() ?? 0,
      ),
      directories: [
        for (final entry in directories.cast<YamlMap>())
          DirectoryThreshold(
            path: entry['path'] as String,
            minPercent: _toDouble(entry['min_percent']) ?? 0,
          ),
      ],
      total: TotalThreshold(
        minPercent: _toDouble(total?['min_percent']) ?? 0,
        maxDropPercent: _toDouble(total?['max_drop_percent']) ?? 0,
      ),
    );
  }

  final String mode;
  final List<String> excludePatterns;
  final DiffThreshold diff;
  final List<DirectoryThreshold> directories;
  final TotalThreshold total;

  bool get enforce => mode == 'enforce';

  List<Glob> get excludeGlobs => [
    for (final pattern in excludePatterns) Glob(pattern),
  ];
}

double? _toDouble(Object? value) => (value as num?)?.toDouble();
