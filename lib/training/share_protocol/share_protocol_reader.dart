import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_codec.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_display.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_elements.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_issues.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_legacy.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_results.dart';

/// Public entry point for reading new and historical share messages.
abstract final class ShareProtocolReader {
  /// Decodes and parses one raw token.
  static ShareProtocolResult readToken(
    String token, {
    ShareProtocolEnvironment? environment,
    String? markerVersion,
    String? behaviorId,
    String? inputKind,
  }) {
    final env = environment ?? ShareProtocolEnvironment.firstPhaseReader();
    if (token.length > ShareProtocolLimits.tokenAsciiChars) {
      return _fatal(
        token,
        inputKind,
        'limit',
        message: 'Token exceeds 1024 characters.',
      );
    }
    final ShareProtocolEnvelope envelope;
    try {
      envelope = ShareProtocolCodec.decodeToken(token);
    } on ShareProtocolEnvelopeException catch (error) {
      return _fatal(
        token,
        inputKind,
        error.reason,
        message: 'Envelope could not be decoded.',
      );
    }
    final lexer = ShareJsonLexer(envelope.rawJson);
    final ShareJsonNode root;
    try {
      root = lexer.parseDocument();
    } on ShareJsonFatal catch (error) {
      return _fatal(
        token,
        inputKind,
        error.reason,
        message: 'JSON document is not a valid object.',
      );
    }
    final rootHasE = root.field('e') != null;
    final versionNode = root.field('v');
    final hasV = versionNode != null;
    if (hasV &&
        versionNode.kind == ShareJsonKind.number &&
        versionNode.intValue == null) {
      return _fatal(token, inputKind, 'envelope', message: 'Bad v marker.');
    }
    if (markerVersion != null) {
      final expected = markerVersion == 'v2' ? 2 : 1;
      final matches = markerVersion == 'new'
          ? rootHasE && !hasV
          : versionNode != null &&
                versionNode.kind == ShareJsonKind.number &&
                versionNode.intValue == expected &&
                !rootHasE;
      if (!matches) {
        return _fatal(
          token,
          inputKind,
          'marker',
          message: 'Marker does not match root version.',
        );
      }
    }
    if (rootHasE && hasV) {
      return _fatal(
        token,
        inputKind,
        'marker',
        message: 'Root contains both new and legacy markers.',
      );
    }
    if (!rootHasE) {
      if (versionNode == null ||
          versionNode.kind != ShareJsonKind.number ||
          versionNode.intValue == null) {
        return _fatal(
          token,
          inputKind,
          'envelope',
          message: 'Missing protocol marker.',
        );
      }
      final raw = shareRawFromJsonNode(root);
      final legacy =
          ShareLegacyAdapter.fromRaw(
              raw,
              markerVersion: markerVersion,
              behaviorId: behaviorId,
            )
            ..token = token
            ..inputKind = inputKind;
      return legacy;
    }
    return _readNew(token, inputKind, root, lexer.issues, env, envelope.bytes);
  }

  static ShareProtocolResult _readNew(
    String token,
    String? inputKind,
    ShareJsonNode root,
    List<ShareJsonIssue> issues,
    ShareProtocolEnvironment env,
    int jsonBytes,
  ) {
    final rootDuplicate = issues.any(
      (issue) => issue.path == '/' && issue.reason == 'duplicate',
    );
    if (rootDuplicate) {
      return _fatal(
        token,
        inputKind,
        'envelope',
        message: 'Duplicate root key.',
      );
    }
    final eNode = root.field('e');
    if (eNode == null || eNode.kind != ShareJsonKind.array) {
      return _fatal(
        token,
        inputKind,
        'envelope',
        message: 'Root e must be an array.',
      );
    }
    final ctx = ShareReadContext(env);
    try {
      ShareElementReader.readAll(ctx, eNode.items);
    } on ShareJsonFatal catch (error) {
      return _fatal(
        token,
        inputKind,
        error.reason,
        message: 'Element tree violates limits.',
      );
    }
    ShareIssueApplier.apply(ctx, issues);
    _readUnknownRootKeys(ctx, root);
    _checkPrerequisites(ctx);
    _checkDuplicates(ctx);
    _checkCrossElementRules(ctx);
    final ops = ShareResultEvaluator.operations(ctx);
    final dims = ShareResultEvaluator.dimensions(ctx);
    return ShareProtocolResult()
      ..format = 'new'
      ..inputKind = inputKind
      ..token = token
      ..elements = ctx.topLevel
      ..diagnostics = ctx.diagnostics
      ..operations = ops
      ..phase1 = ShareResultEvaluator.phase1(ctx, ops)
      ..summary = dims['summary']!
      ..validity = dims['validity']!
      ..support = dims['support']!
      ..canForward = true
      ..display = ShareProtocolDisplay.build(ctx, token);
  }

  static void _readUnknownRootKeys(ShareReadContext ctx, ShareJsonNode root) {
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

  static void _checkPrerequisites(ShareReadContext ctx) {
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

  static void _checkDuplicates(ShareReadContext ctx) {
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

  static void _checkCrossElementRules(ShareReadContext ctx) {
    ShareProtocolElement? settings;
    ShareProtocolElement? difficulty;
    ShareProtocolElement? challenge;
    for (final element in ctx.topLevel) {
      if (element.typeId == 's' && element.known) settings = element;
      if (element.typeId == 'd' && element.known) difficulty = element;
      if (element.typeId == 'c' && element.known) challenge = element;
    }
    if (settings == null) return;
    if (difficulty != null &&
        settings.data['m'] != null &&
        difficulty.data['m'] != null &&
        settings.data['m'] != difficulty.data['m']) {
      ctx.addDiag(
        ShareProtocolDiagnostic(settings.path, 'conflict', <String>[
            'd',
            's',
            'c',
          ])
          ..field = 'm'
          ..invalidates = false
          ..supportImpact = false,
        settings,
      );
    }
    _checkResourceScopes(ctx, settings, challenge);
  }

  static void _checkResourceScopes(
    ShareReadContext ctx,
    ShareProtocolElement settings,
    ShareProtocolElement? challenge,
  ) {
    if (challenge == null) return;
    final phonics = settings.data['ph'];
    final contest = settings.data['c'];
    for (final category in <String>['pool', 'audio', 'rules']) {
      final id = challenge.data[category];
      if (id is! String) continue;
      final scope = ctx.environment.scopeOf(id);
      if (scope == null) continue;
      if (phonics is String &&
          scope['phonics'] != null &&
          scope['phonics'] != phonics) {
        _addScopeConflict(ctx, settings, 'ph');
        return;
      }
      if (contest is String &&
          scope['contest'] != null &&
          scope['contest'] != contest) {
        _addScopeConflict(ctx, settings, 'c');
        return;
      }
    }
  }

  static void _addScopeConflict(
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

  static ShareProtocolResult _fatal(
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
}
