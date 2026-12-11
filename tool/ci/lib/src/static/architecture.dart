import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Layering policy for `lib/`: which layer may import what, and which calls are
/// banned outright (docs/design/ci_coverage_and_static_analysis_design.md §2.3).
class ArchitecturePolicy {
  new({
    required this.domainPaths,
    required this.domainForbidden,
    required this.nativePaths,
    required this.nativeExcept,
    required this.nativeForbidden,
    required this.callPaths,
    required this.forbiddenCalls,
    required this.allow,
  });

  factory parse(YamlMap yaml) {
    final allow = <ArchitectureException>[];
    for (final entry in (yaml['allow'] as YamlList?) ?? YamlList()) {
      final map = entry as YamlMap;
      allow.add(
        ArchitectureException(
          file: map['file'] as String,
          rule: map['rule'] as String,
          reason: (map['reason'] as String?) ?? '',
        ),
      );
    }

    return ArchitecturePolicy(
      domainPaths: parseGlobs(yaml['domain_paths']),
      domainForbidden: parseGlobs(yaml['domain_forbidden']),
      nativePaths: parseGlobs(yaml['native_paths']),
      nativeExcept: parseGlobs(yaml['native_except']),
      nativeForbidden: parseGlobs(yaml['native_forbidden']),
      callPaths: parseGlobs(yaml['call_paths']),
      forbiddenCalls: parseStrings(yaml['forbidden_calls']),
      allow: allow,
    );
  }

  /// Files that belong to the domain core.
  final List<Glob> domainPaths;

  /// Imports the domain core must never make.
  final List<Glob> domainForbidden;

  /// Files the native/browser import ban applies to.
  final List<Glob> nativePaths;

  /// Files exempt from the native/browser import ban (the platform layer and
  /// web conditional implementations are exactly where those APIs belong).
  final List<Glob> nativeExcept;

  final List<Glob> nativeForbidden;
  final List<Glob> callPaths;
  final List<String> forbiddenCalls;

  /// Tracked exceptions. The check fails when an entry is no longer needed, so
  /// this list can only shrink.
  final List<ArchitectureException> allow;
}

class ArchitectureException {
  new({required this.file, required this.rule, required this.reason});

  final String file;
  final String rule;
  final String reason;
}

/// Runs the three layering rules from the design over [index].
StaticCheckResult checkArchitecture({
  required RepoIndex index,
  required ArchitecturePolicy policy,
}) {
  final findings = <StaticFinding>[];
  final usedExceptions = <String>{};
  final notes = <String>[];

  bool allowed(String file, String rule) {
    for (final exception in policy.allow) {
      if (exception.file == file && exception.rule == rule) {
        usedExceptions.add('$file|$rule');
        return true;
      }
    }
    return false;
  }

  for (final file in index.files.values) {
    final imports = <({String uri, String? resolved})>[
      for (final uri in file.importUris)
        (uri: uri, resolved: index.resolve(file.path, uri)),
    ];

    if (_matchesAny(policy.domainPaths, file.path)) {
      for (final import in imports) {
        if (!_matchesAnyUri(
          policy.domainForbidden,
          import.uri,
          import.resolved,
        )) {
          continue;
        }
        if (allowed(file.path, 'domain_layer')) {
          continue;
        }
        findings.add(
          StaticFinding(
            check: 'architecture',
            file: file.path,
            message:
                'The domain layer must not depend on presentation code '
                '(`${import.uri}`). Move the shared type down or keep the '
                'widget concern in `lib/ui/`.',
          ),
        );
      }
    }

    if (_matchesAny(policy.nativePaths, file.path) &&
        !_matchesAny(policy.nativeExcept, file.path)) {
      for (final import in imports) {
        if (!_matchesAnyUri(
          policy.nativeForbidden,
          import.uri,
          import.resolved,
        )) {
          continue;
        }
        if (allowed(file.path, 'native_imports')) {
          continue;
        }
        findings.add(
          StaticFinding(
            check: 'architecture',
            file: file.path,
            message:
                'Only `lib/platform/**` and `*_web.dart` implementations may '
                'bind to browser/desktop APIs (`${import.uri}`).',
          ),
        );
      }
    }

    if (_matchesAny(policy.callPaths, file.path) &&
        policy.forbiddenCalls.isNotEmpty) {
      final calls = _ForbiddenCallVisitor(policy.forbiddenCalls);
      file.unit.accept(calls);
      for (final offset in calls.offsets) {
        findings.add(
          StaticFinding(
            check: 'architecture',
            file: file.path,
            line: file.lineOf(offset),
            message:
                'Production code logs through `AppLogger`, not '
                '`${calls.nameAt(offset)}()`.',
          ),
        );
      }
    }
  }

  for (final exception in policy.allow) {
    if (!usedExceptions.contains('${exception.file}|${exception.rule}')) {
      findings.add(
        StaticFinding(
          check: 'architecture',
          file: exception.file,
          message:
              'Stale exception for rule `${exception.rule}`: the file no '
              'longer violates it. Remove the entry from '
              '`tool/ci/static_checks.yaml`.',
        ),
      );
    } else {
      notes.add(
        'Tracked architecture exception: `${exception.file}` '
        '(${exception.rule}) — ${exception.reason}',
      );
    }
  }

  return StaticCheckResult(
    name: 'Architecture layering',
    findings: findings,
    notes: notes,
    counts: {'files': index.files.length, 'exceptions': policy.allow.length},
  );
}

bool _matchesAny(List<Glob> globs, String path) =>
    globs.any((glob) => glob.matches(path));

bool _matchesAnyUri(List<Glob> globs, String uri, String? resolvedPath) =>
    globs.any((glob) => matchesAnyUri(glob, uri, resolvedPath));

/// Collects `print()` and `debugPrint()` invocations.
class _ForbiddenCallVisitor extends RecursiveAstVisitor<void> {
  new(this.forbidden);

  final List<String> forbidden;
  final List<int> offsets = <int>[];
  final Map<int, String> names = <int, String>{};

  String nameAt(int offset) => names[offset] ?? '';

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null && forbidden.contains(node.methodName.name)) {
      offsets.add(node.offset);
      names[node.offset] = node.methodName.name;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    final function = node.function;
    if (function is SimpleIdentifier && forbidden.contains(function.name)) {
      offsets.add(node.offset);
      names[node.offset] = function.name;
    }
    super.visitFunctionExpressionInvocation(node);
  }
}
