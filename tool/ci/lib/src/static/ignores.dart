import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/findings.dart';
import 'package:ssb_ci/src/static/repo_index.dart';
import 'package:yaml/yaml.dart';

/// `// ignore` governance (docs/design/quality_gates_strict.md §8): generated
/// code aside, no suppression is allowed. A frozen ledger can carry reviewed
/// historical suppressions, but the strict target keeps it empty.
class IgnoresPolicy {
  new({
    required this.allowIgnoreForFile,
    required this.allowNewIgnores,
    required this.sensitiveRules,
    required this.frozen,
  });

  factory parse(YamlMap yaml) {
    final frozen = <String>{};
    for (final entry in (yaml['frozen'] as YamlList?) ?? YamlList()) {
      final map = entry as YamlMap;
      frozen.add('${map['file']}|${map['rule']}');
    }
    return IgnoresPolicy(
      allowIgnoreForFile: (yaml['allow_ignore_for_file'] as bool?) ?? true,
      allowNewIgnores: (yaml['allow_new_ignores'] as bool?) ?? true,
      sensitiveRules: parseStrings(yaml['sensitive_rules']),
      frozen: frozen,
    );
  }

  final bool allowIgnoreForFile;
  final bool allowNewIgnores;
  final List<String> sensitiveRules;
  final Set<String> frozen;
}

/// Audits every `// ignore` / `// ignore_for_file` directive in [scope].
StaticCheckResult checkIgnores({
  required RepoIndex index,
  required List<Glob> scope,
  required List<Glob> generated,
  required IgnoresPolicy policy,
}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];
  var suppressions = 0;
  final usedFrozen = <String>{};

  for (final file in index.files.values) {
    if (!scope.any((glob) => glob.matches(file.path))) {
      continue;
    }
    final isGenerated = generated.any((glob) => glob.matches(file.path));
    final commentsByLine = {
      for (final comment in file.comments) comment.line: comment,
    };

    for (final comment in file.comments) {
      final directive = comment.ignoreDirective;
      if (directive == null) {
        continue;
      }
      final isFileWide = directive.group(1) == 'ignore_for_file';
      final entries = _entries(directive.group(2) ?? '');

      for (final entry in entries) {
        if (isGenerated) {
          continue;
        }
        suppressions++;
        final key = '${file.path}|${entry.rule}';
        final frozen = policy.frozen.contains(key);
        if (frozen) {
          usedFrozen.add(key);
        }

        if (isFileWide && !policy.allowIgnoreForFile && !frozen) {
          findings.add(
            StaticFinding(
              check: 'ignores',
              file: file.path,
              line: comment.line,
              message:
                  '`ignore_for_file` is banned. Fix the code or scope a '
                  'single-line suppression with a written reason.',
            ),
          );
          continue;
        }
        if (entry.rule == 'type=lint') {
          findings.add(
            StaticFinding(
              check: 'ignores',
              file: file.path,
              line: comment.line,
              message:
                  '`type=lint` disables every lint for the whole file. Scope '
                  'the suppression to the rule that actually fires, or add the '
                  'file to the generated-code excludes.',
            ),
          );
          continue;
        }
        if (!policy.allowNewIgnores && !frozen) {
          findings.add(
            StaticFinding(
              check: 'ignores',
              file: file.path,
              line: comment.line,
              message:
                  'New `// ignore` directives are banned. Fix the underlying '
                  'issue instead of suppressing `${entry.rule}`.',
            ),
          );
          continue;
        }
        if (!policy.sensitiveRules.contains(entry.rule)) {
          continue;
        }
        final reason = entry.reason.isNotEmpty
            ? entry.reason
            : _reasonAbove(commentsByLine, comment.line);
        if (reason.isEmpty) {
          findings.add(
            StaticFinding(
              check: 'ignores',
              file: file.path,
              line: comment.line,
              message:
                  'Suppressing `${entry.rule}` needs a written reason: add one '
                  'on the same line, or a comment line directly above.',
            ),
          );
          continue;
        }
        notes.add(
          'Sensitive suppression: `${file.path}:${comment.line}` '
          '${isFileWide ? '(file-wide) ' : ''}${entry.rule} — $reason',
        );
      }
    }
  }

  for (final key in policy.frozen) {
    if (!usedFrozen.contains(key)) {
      findings.add(
        StaticFinding(
          check: 'ignores',
          file: key.split('|').first,
          message:
              'Stale frozen ignore `$key`: no matching directive any more. '
              'Remove the entry.',
        ),
      );
    }
  }

  return StaticCheckResult(
    name: 'Ignore audit',
    findings: findings,
    notes: notes,
    counts: {
      'files': index.files.length,
      'sensitiveSuppressions': suppressions,
    },
  );
}

class _IgnoreEntry {
  new({required this.rule, required this.reason});

  final String rule;
  final String reason;
}

/// Splits `rule_a, rule_b -- reason` into rule ids with their trailing text.
List<_IgnoreEntry> _entries(String body) {
  final entries = <_IgnoreEntry>[];
  for (final raw in body.split(',')) {
    final segment = raw.trim();
    if (segment.isEmpty) {
      continue;
    }
    final pieces = segment.split(RegExp(r'\s+'));
    entries.add(
      _IgnoreEntry(rule: pieces.first, reason: pieces.skip(1).join(' ').trim()),
    );
  }
  return entries;
}

/// The comment line directly above counts as the reason, unless it is another
/// ignore directive (the repo convention documented in `document_ignores`).
String _reasonAbove(Map<int, SourceComment> comments, int line) {
  final above = comments[line - 1];
  if (above == null || above.ignoreDirective != null) {
    return '';
  }
  return above.text.replaceAll(RegExp(r'^//+\s*'), '').trim();
}
