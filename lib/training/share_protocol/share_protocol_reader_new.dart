import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_display.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_elements.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_issues.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_results.dart';

/// Reads a new-protocol root after the envelope and marker checks.
ShareProtocolResult readNewShareProtocol(
  ({String token, String? inputKind}) source,
  ({
    ShareJsonNode root,
    List<ShareJsonIssue> issues,
    ShareProtocolEnvironment env,
  })
  document,
) {
  if (_hasRootDuplicate(document.issues)) {
    return shareProtocolFatal(
      source.token,
      source.inputKind,
      'envelope',
      message: 'Duplicate root key.',
    );
  }
  final eNode = document.root.field('e');
  if (eNode == null || eNode.kind != ShareJsonKind.array) {
    return shareProtocolFatal(
      source.token,
      source.inputKind,
      'envelope',
      message: 'Root e must be an array.',
    );
  }
  final ctx = ShareReadContext(document.env);
  try {
    ShareElementReader.readAll(ctx, eNode.items);
  } on ShareJsonFatal catch (error) {
    return shareProtocolFatal(
      source.token,
      source.inputKind,
      error.reason,
      message: 'Element tree violates limits.',
    );
  }
  _runChecks(ctx, document.root, document.issues);
  return _buildResult(ctx, source);
}

/// Builds an unreadable result carrying one fatal diagnostic.
ShareProtocolResult shareProtocolFatal(
  String? token,
  String? inputKind,
  String reason, {
  required String message,
}) {
  final diag = ShareProtocolDiagnostic(
    '/',
    reason,
    ShareProtocolLimits.operationKeys,
  )..invalidates = true;
  final result = ShareProtocolResult()
    ..format = 'unreadable'
    ..inputKind = inputKind
    ..token = token
    ..diagnostics = <ShareProtocolDiagnostic>[diag]
    ..operations = <String, String>{
      for (final key in ShareProtocolLimits.operationKeys)
        key: ShareProtocolLimits.notApplicable,
    }
    ..canForward = false;
  result.display['fatalMessage'] = message;
  return result;
}

bool _hasRootDuplicate(List<ShareJsonIssue> issues) {
  return issues.any(
    (issue) => issue.path == '/' && issue.reason == 'duplicate',
  );
}

void _runChecks(
  ShareReadContext ctx,
  ShareJsonNode root,
  List<ShareJsonIssue> issues,
) {
  ShareIssueApplier.apply(ctx, issues);
  _readUnknownRootKeys(ctx, root);
  _checkPrerequisites(ctx);
  _checkDuplicates(ctx);
  _checkCrossElementRules(ctx);
}

ShareProtocolResult _buildResult(
  ShareReadContext ctx,
  ({String token, String? inputKind}) source,
) {
  final ops = ShareResultEvaluator.operations(ctx);
  final dims = ShareResultEvaluator.dimensions(ctx);
  return ShareProtocolResult()
    ..format = 'new'
    ..inputKind = source.inputKind
    ..token = source.token
    ..elements = ctx.topLevel
    ..diagnostics = ctx.diagnostics
    ..operations = ops
    ..phase1 = ShareResultEvaluator.phase1(ctx, ops)
    ..summary = dims['summary']!
    ..validity = dims['validity']!
    ..support = dims['support']!
    ..canForward = true
    ..display = ShareProtocolDisplay.build(ctx, source.token);
}

void _readUnknownRootKeys(ShareReadContext ctx, ShareJsonNode root) {
  for (final entry in root.entries) {
    if (entry.key == 'e') continue;
    final diag =
        ShareProtocolDiagnostic('/${entry.key}', 'unknown_value', <String>[
            'd',
            's',
            'c',
          ])
          ..key = entry.key
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag);
  }
}

void _checkPrerequisites(ShareReadContext ctx) {
  final types = ctx.topLevel.map((element) => element.typeId).toSet();
  final hasC = types.contains('c');
  final hasS = types.contains('s');
  final hasD = types.contains('d');
  if (hasC && !hasS) {
    ctx.addDiag(
      ShareProtocolDiagnostic('/e', 'missing', <String>['s', 'c'])
        ..element = 's',
    );
  }
  if ((hasC || hasS) && !hasD) {
    ctx.addDiag(
      ShareProtocolDiagnostic('/e', 'missing', <String>['d', 's', 'c'])
        ..element = 'd',
    );
  }
}

void _checkDuplicates(ShareReadContext ctx) {
  final grouped = <String, List<ShareProtocolElement>>{};
  for (final element in ctx.topLevel) {
    if (!element.known) continue;
    grouped
        .putIfAbsent(element.typeId, () => <ShareProtocolElement>[])
        .add(element);
  }
  for (final entry in grouped.entries) {
    if (entry.value.length < 2) continue;
    ctx.messageInvalid = true;
    for (final element in entry.value) {
      final diag =
          ShareProtocolDiagnostic(
              element.path,
              'duplicate',
              ctx.duplicateDataOps(element.typeId),
            )
            ..type = element.typeId
            ..invalidates = true;
      ctx.addDiag(diag, element);
    }
  }
}

void _checkCrossElementRules(ShareReadContext ctx) {
  final settings = _lastKnown(ctx, 's');
  if (settings == null) return;
  _checkModeConflict(ctx, settings, _lastKnown(ctx, 'd'));
  _checkResourceScopes(ctx, settings, _lastKnown(ctx, 'c'));
}

ShareProtocolElement? _lastKnown(ShareReadContext ctx, String typeId) {
  ShareProtocolElement? found;
  for (final element in ctx.topLevel) {
    if (element.known && element.typeId == typeId) found = element;
  }
  return found;
}

void _checkModeConflict(
  ShareReadContext ctx,
  ShareProtocolElement settings,
  ShareProtocolElement? difficulty,
) {
  if (difficulty == null) return;
  final mode = settings.data['m'];
  final other = difficulty.data['m'];
  if (mode == null || other == null || mode == other) return;
  ctx.addDiag(
    ShareProtocolDiagnostic(settings.path, 'conflict', <String>['d', 's', 'c'])
      ..field = 'm'
      ..invalidates = false
      ..supportImpact = false,
    settings,
  );
}

void _checkResourceScopes(
  ShareReadContext ctx,
  ShareProtocolElement settings,
  ShareProtocolElement? challenge,
) {
  if (challenge == null) return;
  for (final category in <String>['pool', 'audio', 'rules']) {
    final id = challenge.data[category];
    if (id is! String) continue;
    final scope = ctx.environment.scopeOf(id);
    if (scope == null) continue;
    if (_hasScopeConflict(ctx, settings, scope)) return;
  }
}

bool _hasScopeConflict(
  ShareReadContext ctx,
  ShareProtocolElement settings,
  Map<String, String> scope,
) {
  final phonics = settings.data['ph'];
  if (phonics is String &&
      scope['phonics'] != null &&
      scope['phonics'] != phonics) {
    _addScopeConflict(ctx, settings, 'ph');
    return true;
  }
  final contest = settings.data['c'];
  if (contest is String &&
      scope['contest'] != null &&
      scope['contest'] != contest) {
    _addScopeConflict(ctx, settings, 'c');
    return true;
  }
  return false;
}

void _addScopeConflict(
  ShareReadContext ctx,
  ShareProtocolElement settings,
  String field,
) {
  ctx.addDiag(
    ShareProtocolDiagnostic(settings.path, 'conflict', <String>['s', 'c'])
      ..field = field
      ..invalidates = false
      ..supportImpact = true,
    settings,
  );
}
