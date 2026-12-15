import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/expiry.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// Layering policy for `lib/`: which layer may import what, and which calls are
/// banned outright (docs/design/quality_gates_strict.md §7).
class ArchitecturePolicy {
  new({
    required this.domainPaths,
    required this.domainForbidden,
    required this.statePaths,
    required this.stateForbidden,
    required this.uiPaths,
    required this.uiForbidden,
    required this.moduleInternalGlobs,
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
          yaml: map,
        ),
      );
    }

    return ArchitecturePolicy(
      domainPaths: parseGlobs(yaml['domain_paths']),
      domainForbidden: parseGlobs(yaml['domain_forbidden']),
      statePaths: parseGlobs(yaml['state_paths']),
      stateForbidden: parseGlobs(yaml['state_forbidden']),
      uiPaths: parseGlobs(yaml['ui_paths']),
      uiForbidden: parseGlobs(yaml['ui_forbidden']),
      moduleInternalGlobs: parseGlobs(yaml['module_internal_globs']),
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

  /// State-management files and the presentation/storage imports they forbid.
  final List<Glob> statePaths;
  final List<Glob> stateForbidden;

  /// UI files and the low-level package imports they forbid.
  final List<Glob> uiPaths;
  final List<Glob> uiForbidden;

  /// Cross-module imports of another module's `internal/` or `src/` subtree.
  final List<Glob> moduleInternalGlobs;

  /// Files the native/browser import ban applies to.
  final List<Glob> nativePaths;

  /// Files exempt from the native/browser import ban.
  final List<Glob> nativeExcept;

  final List<Glob> nativeForbidden;
  final List<Glob> callPaths;
  final List<String> forbiddenCalls;

  /// Tracked exceptions. The check fails when an entry is no longer needed, so
  /// this list can only shrink.
  final List<ArchitectureException> allow;
}

class ArchitectureException {
  new({
    required this.file,
    required this.rule,
    required this.reason,
    required this.yaml,
  });

  final String file;
  final String rule;
  final String reason;
  final YamlMap yaml;
}

/// Runs every layering rule from the design over [index].
StaticCheckResult checkArchitecture({
  required RepoIndex index,
  required ArchitecturePolicy policy,
  required DateTime asOf,
  required int maxExceptionDays,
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
      _checkForbidden(
        file: file,
        imports: imports,
        forbidden: policy.domainForbidden,
        rule: 'domain_layer',
        allowed: allowed,
        findings: findings,
        message:
            'The domain layer must not depend on presentation or state code '
            '(`%s`).',
      );
    }

    if (_matchesAny(policy.statePaths, file.path)) {
      _checkForbidden(
        file: file,
        imports: imports,
        forbidden: policy.stateForbidden,
        rule: 'state_layer',
        allowed: allowed,
        findings: findings,
        message:
            'The state layer must not import UI, widgets or persistence '
            'packages (`%s`).',
      );
    }

    if (_matchesAny(policy.uiPaths, file.path)) {
      _checkForbidden(
        file: file,
        imports: imports,
        forbidden: policy.uiForbidden,
        rule: 'ui_layer',
        allowed: allowed,
        findings: findings,
        message:
            'The UI layer must not import low-level packages directly '
            '(`%s`). Route through a port in `lib/state/` or `lib/platform/`.',
      );
    }

    final importerModule = _moduleOf(file.path);
    for (final import in imports) {
      final resolved = import.resolved;
      if (resolved == null) {
        continue;
      }
      if (!_matchesAny(policy.moduleInternalGlobs, resolved)) {
        continue;
      }
      final targetModule = _moduleOf(resolved);
      if (importerModule == null ||
          targetModule == null ||
          importerModule == targetModule) {
        continue;
      }
      if (allowed(file.path, 'module_internal')) {
        continue;
      }
      findings.add(
        StaticFinding(
          check: 'architecture',
          file: file.path,
          message:
              'Cross-module import of internal code (`${import.uri}` -> '
              '`$resolved`). Move the shared type into a public module '
              'surface.',
        ),
      );
    }

    if (_matchesAny(policy.nativePaths, file.path) &&
        !_matchesAny(policy.nativeExcept, file.path)) {
      _checkForbidden(
        file: file,
        imports: imports,
        forbidden: policy.nativeForbidden,
        rule: 'native_imports',
        allowed: allowed,
        findings: findings,
        message:
            'Only `lib/platform/**` and `*_web.dart` implementations may bind '
            'to browser/desktop APIs (`%s`).',
      );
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
    final hasMeta =
        exception.yaml.containsKey('owner') ||
        exception.yaml.containsKey('issue') ||
        exception.yaml.containsKey('expires');
    final meta = hasMeta
        ? ExceptionMeta.parse(
            yaml: exception.yaml,
            file: exception.file,
            rule: exception.rule,
            asOf: asOf,
            maxDays: maxExceptionDays,
            findings: findings,
            notes: notes,
          )
        : null;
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
      continue;
    }
    if (meta != null) {
      notes.add(
        'Tracked architecture exception: `${exception.file}` '
        '(${exception.rule}) owned by ${meta.owner}, ${meta.issue}, until '
        '${meta.expires.toIso8601String().substring(0, 10)} — '
        '${exception.reason}',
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

void _checkForbidden({
  required SourceFile file,
  required List<({String uri, String? resolved})> imports,
  required List<Glob> forbidden,
  required String rule,
  required bool Function(String file, String rule) allowed,
  required List<StaticFinding> findings,
  required String message,
}) {
  for (final import in imports) {
    if (!_matchesAnyUri(forbidden, import.uri, import.resolved)) {
      continue;
    }
    if (allowed(file.path, rule)) {
      continue;
    }
    findings.add(
      StaticFinding(
        check: 'architecture',
        file: file.path,
        message: message.replaceFirst('%s', import.uri),
      ),
    );
  }
}

bool _matchesAny(List<Glob> globs, String path) =>
    globs.any((glob) => glob.matches(path));

bool _matchesAnyUri(List<Glob> globs, String uri, String? resolvedPath) =>
    globs.any((glob) => matchesAnyUri(glob, uri, resolvedPath));

/// The top-level `lib/<module>` a file belongs to, or null for `lib/` root
/// files.
String? _moduleOf(String path) {
  if (!path.startsWith('lib/')) {
    return null;
  }
  final rest = path.substring(4);
  final slash = rest.indexOf('/');
  return slash == -1 ? null : 'lib/${rest.substring(0, slash)}';
}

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
