import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

/// Maps non-fatal lexer issues to protocol diagnostics with operation scope.
abstract final class ShareIssueApplier {
  /// Applies all lexer [issues] collected while parsing one root object.
  static void apply(ShareReadContext ctx, List<ShareJsonIssue> issues) {
    for (final issue in issues) {
      if (_insideExtension(issue.path)) continue;
      ctx.lexerPaths.add(issue.path);
      if (issue.reason != 'duplicate') continue;
    }
    for (final issue in issues) {
      if (_insideExtension(issue.path)) continue;
      _applyOne(ctx, issue);
    }
  }

  static bool _insideExtension(String path) {
    for (final segment in path.split('/')) {
      if (segment == 'x') return true;
    }
    return false;
  }

  static void _applyOne(ShareReadContext ctx, ShareJsonIssue issue) {
    final element = ctx.elementForPath(issue.path);
    if (element == null) {
      final diag = ShareProtocolDiagnostic(
        issue.path,
        issue.reason,
        ShareProtocolLimits.operationKeys,
      )..invalidates = true;
      ctx.addDiag(diag);
      return;
    }
    final diag = _buildDiagnostic(ctx, element, issue);
    ctx.addDiag(diag, element);
  }

  static ShareProtocolDiagnostic _buildDiagnostic(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonIssue issue,
  ) {
    final affected = _affectedFor(ctx, element, issue);
    final diag = ShareProtocolDiagnostic(issue.path, issue.reason, affected)
      ..invalidates = true
      ..supportImpact = true;
    return diag;
  }

  static List<String> _affectedFor(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonIssue issue,
  ) {
    if (issue.reason == 'duplicate') {
      return _duplicateAffected(ctx, element, issue);
    }
    final spec = _fieldSpecFor(element, issue.path);
    if (issue.reason == 'limit') {
      return _limitAffected(ctx, element, spec);
    }
    return _malformedAffected(ctx, element, spec);
  }

  static List<String> _duplicateAffected(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonIssue issue,
  ) {
    final dataPath = '${element.path}/d';
    if (issue.path == dataPath || issue.path == element.path) {
      return ctx.duplicateDataOps(element.typeId);
    }
    return ctx.necessaryOps(element.typeId);
  }

  static List<String> _limitAffected(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareProtocolFieldSpec? spec,
  ) {
    if (spec?.type == 'string') {
      return _withoutForward(ctx, spec!);
    }
    return ctx.necessaryOps(element.typeId);
  }

  static List<String> _malformedAffected(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareProtocolFieldSpec? spec,
  ) {
    final type = spec?.type;
    if (type == 'int') return _intMalformedOps(ctx, element.typeId);
    if (type == 'string' || type == 'bool') {
      return _withoutForward(ctx, spec!);
    }
    return ctx.necessaryOps(element.typeId);
  }

  static List<String> _withoutForward(
    ShareReadContext ctx,
    ShareProtocolFieldSpec spec,
  ) {
    return ctx.orderedOps(
      spec.affectedOperations.where((op) => op != 'forward'),
    );
  }

  static ShareProtocolFieldSpec? _fieldSpecFor(
    ShareProtocolElement element,
    String path,
  ) {
    final prefix = '${element.path}/d/';
    if (!path.startsWith(prefix)) return null;
    final key = path.substring(prefix.length).replaceAll('/', '.');
    return ShareProtocolSchema.field(element.typeId, key);
  }

  static List<String> _intMalformedOps(ShareReadContext ctx, String typeId) {
    return switch (typeId) {
      'r' => ctx.orderedOps(<String>[
        'savePoster',
        if (ctx.hasChallengeElement) 'c',
      ]),
      'o' || 'v' || 'p' => <String>['view'],
      's' => <String>['s', 'c'],
      'c' => <String>['c'],
      _ => <String>['d', 's', 'c'],
    };
  }
}
