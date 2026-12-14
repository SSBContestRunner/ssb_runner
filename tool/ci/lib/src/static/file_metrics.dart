import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/complexity.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// File-level size and coupling ceilings
/// (docs/design/quality_gates_strict.md §5).
class FileMetricsPolicy {
  new({
    required this.maxLines,
    required this.maxFanout,
    required this.maxPublicApi,
    required this.maxFunctions,
    required this.minPublicSymbolUsagePercent,
    required this.stableFaninThreshold,
  });

  factory parse(YamlMap? yaml) {
    return FileMetricsPolicy(
      maxLines: (yaml?['max_lines'] as num?)?.toInt() ?? 300,
      maxFanout: (yaml?['max_fanout'] as num?)?.toInt() ?? 10,
      maxPublicApi: (yaml?['max_public_api'] as num?)?.toInt() ?? 10,
      maxFunctions: (yaml?['max_functions'] as num?)?.toInt() ?? 30,
      minPublicSymbolUsagePercent:
          (yaml?['min_public_symbol_usage_percent'] as num?)?.toDouble() ??
          80.0,
      stableFaninThreshold:
          (yaml?['stable_fanin_threshold'] as num?)?.toInt() ?? 20,
    );
  }

  final int maxLines;
  final int maxFanout;
  final int maxPublicApi;
  final int maxFunctions;
  final double minPublicSymbolUsagePercent;
  final int stableFaninThreshold;
}

/// A single file's measured size and coupling.
class FileMetrics {
  new({
    required this.file,
    required this.lines,
    required this.fanout,
    required this.fanIn,
    required this.publicApi,
    required this.functions,
  });

  final String file;
  final int lines;
  final int fanout;
  final int fanIn;
  final int publicApi;
  final int functions;
}

/// Measures every production file in [scope] against [policy].
StaticCheckResult checkFileMetrics({
  required RepoIndex index,
  required List<Glob> scope,
  required FileMetricsPolicy policy,
  required void Function(FileMetrics metrics) onMeasured,
}) {
  final graph = index.internalGraph;
  final fanIn = <String, int>{};
  for (final targets in graph.values) {
    for (final target in targets) {
      fanIn[target] = (fanIn[target] ?? 0) + 1;
    }
  }

  final findings = <StaticFinding>[];
  final notes = <String>[];

  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final metrics = FileMetrics(
      file: file.path,
      lines: countEffectiveLines(file.content),
      fanout: graph[file.path]?.length ?? 0,
      fanIn: fanIn[file.path] ?? 0,
      publicApi: countPublicApi(file.unit),
      functions: countFunctions(file.unit),
    );
    onMeasured(metrics);

    if (metrics.lines > policy.maxLines) {
      findings.add(
        StaticFinding(
          check: 'file-metrics',
          file: file.path,
          message:
              'File has ${metrics.lines} logical lines > ${policy.maxLines}. '
              'Split it into focused files.',
        ),
      );
    }
    if (metrics.fanout > policy.maxFanout) {
      findings.add(
        StaticFinding(
          check: 'file-metrics',
          file: file.path,
          message:
              'File imports ${metrics.fanout} internal modules > '
              '${policy.maxFanout}. Reduce its dependencies.',
        ),
      );
    }
    if (metrics.publicApi > policy.maxPublicApi) {
      findings.add(
        StaticFinding(
          check: 'file-metrics',
          file: file.path,
          message:
              'File exposes ${metrics.publicApi} top-level public '
              'declarations > ${policy.maxPublicApi}. Narrow its API.',
        ),
      );
    }
    if (metrics.functions > policy.maxFunctions) {
      findings.add(
        StaticFinding(
          check: 'file-metrics',
          file: file.path,
          message:
              'File declares ${metrics.functions} functions > '
              '${policy.maxFunctions}. Split the class or file.',
        ),
      );
    }
  }

  return StaticCheckResult(
    name: 'File metrics',
    findings: findings,
    notes: notes,
    counts: {'files': index.files.length},
  );
}

/// Top-level public declarations (classes, mixins, enums, typedefs, functions,
/// getters and top-level variables) whose name does not start with `_`.
int countPublicApi(CompilationUnit unit) {
  var count = 0;
  for (final declaration in unit.declarations) {
    final name = switch (declaration) {
      ClassDeclaration() => declaration.namePart.typeName.lexeme,
      EnumDeclaration() => declaration.namePart.typeName.lexeme,
      ExtensionTypeDeclaration() => declaration.namePart.typeName.lexeme,
      MixinDeclaration() => declaration.name.lexeme,
      FunctionDeclaration() => declaration.name.lexeme,
      TypeAlias() => declaration.name.lexeme,
      ExtensionDeclaration() => declaration.name?.lexeme,
      _ => null,
    };
    if (name != null && _isPublic(name)) {
      count++;
    }
    if (declaration is TopLevelVariableDeclaration) {
      for (final variable in declaration.variables.variables) {
        count += _isPublic(variable.name.lexeme) ? 1 : 0;
      }
    }
  }
  return count;
}

bool _isPublic(String name) => !name.startsWith('_');

/// Named functions, methods and constructors declared in [unit].
int countFunctions(CompilationUnit unit) {
  final visitor = _FunctionCounter();
  unit.accept(visitor);
  return visitor.count;
}

class _FunctionCounter extends RecursiveAstVisitor<void> {
  int count = 0;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    count++;
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    count++;
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    count++;
    super.visitConstructorDeclaration(node);
  }
}
