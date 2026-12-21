import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// Computes operation verdicts and parse summary dimensions.
abstract final class ShareResultEvaluator {
  /// Computes per-operation results from applicability and diagnostics.
  static Map<String, String> operations(ShareReadContext ctx) {
    final ops = <String, String>{
      for (final key in ShareProtocolLimits.operationKeys)
        key: ShareProtocolLimits.notApplicable,
    };
    final types = ctx.topLevel.map((element) => element.typeId).toSet();
    ops['view'] = ShareProtocolLimits.available;
    ops['forward'] = ShareProtocolLimits.available;
    if (types.contains('r')) ops['savePoster'] = ShareProtocolLimits.available;
    if (types.contains('d') || types.contains('c')) {
      ops['d'] = ShareProtocolLimits.available;
    }
    if (types.contains('s') || types.contains('c')) {
      ops['s'] = ShareProtocolLimits.available;
    }
    if (types.contains('c')) ops['c'] = ShareProtocolLimits.available;
    for (final diag in ctx.diagnostics) {
      _applyDiagnostic(ops, diag);
    }
    return ops;
  }

  static void _applyDiagnostic(
    Map<String, String> ops,
    ShareProtocolDiagnostic diag,
  ) {
    final result = _diagnosticResult(diag);
    for (final op in diag.affectedOperations) {
      if (op == 'view' || op == 'forward') continue;
      final current = ops[op];
      if (current == null || current == ShareProtocolLimits.notApplicable) {
        continue;
      }
      if (current == ShareProtocolLimits.available ||
          _priority(result) < _priority(current)) {
        ops[op] = result;
      }
    }
  }

  static String _diagnosticResult(ShareProtocolDiagnostic diag) {
    return switch (diag.reason) {
      'unknown_type' ||
      'unknown_value' ||
      'capability' => ShareProtocolLimits.upgradeRequired,
      'resource' => ShareProtocolLimits.resourceUnavailable,
      'carrier' => ShareProtocolLimits.carrierLimit,
      'limit' => ShareProtocolLimits.upgradeRequired,
      'legacy_missing' => ShareProtocolLimits.legacyMissing,
      'retired' => ShareProtocolLimits.retired,
      _ => ShareProtocolLimits.dataError,
    };
  }

  static int _priority(String result) {
    if (result == ShareProtocolLimits.available) return -1;
    final index = ShareProtocolLimits.operationPrimaryOrder.indexOf(result);
    return index < 0 ? 99 : index;
  }

  /// Computes the operation-independent parse summary dimensions.
  static Map<String, String> dimensions(ShareReadContext ctx) {
    final support = _support(ctx);
    final validity = _validity(ctx);
    final summary = _summary(ctx, validity, support);
    return <String, String>{
      'summary': summary,
      'validity': validity,
      'support': support,
    };
  }

  static String _support(ShareReadContext ctx) {
    final hasKnown = ctx.topLevel.any((element) => element.known);
    if (!hasKnown && ctx.topLevel.isNotEmpty) return 'unknown';
    final unknown = ctx.diagnostics.any(
      (diag) => diag.reason == 'unknown_type' || diag.reason == 'unknown_value',
    );
    return unknown ? 'partial' : 'full';
  }

  static String _validity(ShareReadContext ctx) {
    final invalidating = ctx.diagnostics
        .where((diag) => diag.invalidates)
        .toList(growable: false);
    if (invalidating.isNotEmpty) {
      final known = ctx.topLevel.where((element) => element.known).toList();
      final allInvalid =
          known.isNotEmpty &&
          known.every(
            (element) =>
                element.diagnostics.any((diag) => diag.invalidates) ||
                !element.known,
          );
      return allInvalid ? 'invalid' : 'partially_invalid';
    }
    if (ctx.hasUnknownEffect) {
      final custom = ctx.topLevel.any(
        (element) => element.typeId == 'd' && element.data['id'] == 'custom',
      );
      if (custom) return 'unverifiable';
    }
    return 'verified';
  }

  static String _summary(
    ShareReadContext ctx,
    String validity,
    String support,
  ) {
    if (ctx.messageInvalid || validity == 'invalid') return 'invalid';
    if (support == 'unknown') return 'unsupported';
    if (ctx.diagnostics.any((diag) => diag.supportImpact)) {
      return 'partially_supported';
    }
    return 'supported';
  }

  /// Builds the phase 1 projection of operations.
  static Map<String, String> phase1(
    ShareReadContext ctx,
    Map<String, String> operations,
  ) {
    final hasConfig = ctx.topLevel.any(
      (element) => const <String>{'d', 's', 'c'}.contains(element.typeId),
    );
    if (!hasConfig) return <String, String>{};
    final hasSOrC = ctx.topLevel.any(
      (element) => const <String>{'s', 'c'}.contains(element.typeId),
    );
    final out = <String, String>{
      'd': ShareProtocolLimits.previewOnly,
      's': hasSOrC
          ? ShareProtocolLimits.previewOnly
          : ShareProtocolLimits.notApplicable,
    };
    if (hasSOrC) {
      out['c'] = operations['c'] ?? ShareProtocolLimits.notApplicable;
    }
    out['configApply'] = ShareProtocolLimits.previewOnly;
    return out;
  }
}
