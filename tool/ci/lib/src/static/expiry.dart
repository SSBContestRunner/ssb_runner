import 'package:ssb_ci/src/static/findings.dart';
import 'package:yaml/yaml.dart';

/// Exception-debt governance: every tracked exception must name an owner, an
/// issue and an expiry date no more than the configured window out
/// (docs/design/quality_gates_strict.md §11, §14).
class ExceptionMeta {
  new({required this.owner, required this.issue, required this.expires});

  final String owner;
  final String issue;
  final DateTime expires;

  static final _ownerPattern = RegExp(r'^@[a-zA-Z0-9-]+$');
  static final _issuePattern = RegExp(r'^#\d+$');
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Parses and validates [yaml], appending findings for a missing or malformed
  /// field, an expired exception and one that outlives the policy window.
  static ExceptionMeta? parse({
    required YamlMap yaml,
    required String file,
    required String rule,
    required DateTime asOf,
    required int maxDays,
    required List<StaticFinding> findings,
    required List<String> notes,
  }) {
    final owner = yaml['owner'] as String?;
    final issue = yaml['issue'] as String?;
    final expires = yaml['expires'] as String?;
    var ok = true;

    if (owner == null || !_ownerPattern.hasMatch(owner)) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message:
              'Exception `$rule` needs `owner: @<github-handle>`; got '
              '`$owner`.',
        ),
      );
      ok = false;
    }
    if (issue == null || !_issuePattern.hasMatch(issue)) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message: 'Exception `$rule` needs `issue: #<number>`; got `$issue`.',
        ),
      );
      ok = false;
    }
    if (expires == null || !_datePattern.hasMatch(expires)) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message:
              'Exception `$rule` needs `expires: YYYY-MM-DD`; got '
              '`$expires`.',
        ),
      );
      return null;
    }

    final date = DateTime.tryParse(expires);
    if (date == null) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message: 'Exception `$rule` has an invalid `expires: $expires`.',
        ),
      );
      return null;
    }

    final today = DateTime.utc(asOf.year, asOf.month, asOf.day);
    final expiry = DateTime.utc(date.year, date.month, date.day);
    final limit = today.add(Duration(days: maxDays));
    if (expiry.isBefore(today)) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message:
              'Exception `$rule` expired on $expires. Fix the debt or '
              'delete the entry.',
        ),
      );
      ok = false;
    } else if (expiry.isAfter(limit)) {
      findings.add(
        StaticFinding(
          check: 'expiry',
          file: file,
          message:
              'Exception `$rule` expires on $expires, beyond the '
              '$maxDays-day window (limit $limit).',
        ),
      );
      ok = false;
    } else if (expiry.difference(today).inDays <= 14) {
      notes.add('Exception `$rule` expires soon ($expires) — plan the fix.');
    }

    if (!ok || owner == null || issue == null) {
      return null;
    }
    return ExceptionMeta(owner: owner, issue: issue, expires: expiry);
  }
}
