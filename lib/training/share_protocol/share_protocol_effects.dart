import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_difficulty.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

/// Validates parent/child effect relations and difficulty fingerprints.
abstract final class ShareElementEffects {
  /// Validates child relations, missing adjacencies and duplicate effects.
  static void check(ShareReadContext ctx, ShareProtocolElement element) {
    final counts = <String, int>{};
    final childTypes = element.children.map((child) => child.typeId).toSet();
    var reportedMissingAdj = false;
    for (final child in element.children) {
      if (!child.known) continue;
      counts[child.typeId] = (counts[child.typeId] ?? 0) + 1;
      _checkRelations(ctx, element, child);
      if (_needsMissingAdj(child, childTypes) && !reportedMissingAdj) {
        reportedMissingAdj = true;
        _reportMissingAdj(ctx, element);
      }
    }
    _reportDuplicates(ctx, element, counts);
  }

  /// Verifies the difficulty fingerprint when a root difficulty is present.
  static void verifyDifficulty(
    ShareReadContext ctx,
    ShareProtocolElement element,
  ) {
    if (element.typeId == 'd') {
      ShareDifficultyValidator.verifyFingerprint(ctx, element);
    }
  }

  static bool _needsMissingAdj(
    ShareProtocolElement child,
    Set<String> childTypes,
  ) {
    final requiresAdj = child.typeId == 'leak' || child.typeId == 'spl';
    return requiresAdj && !childTypes.contains('adj');
  }

  static void _reportMissingAdj(
    ShareReadContext ctx,
    ShareProtocolElement element,
  ) {
    final diag =
        ShareProtocolDiagnostic(element.path, 'missing', <String>[
            'd',
            's',
            'c',
          ])
          ..field = 'adj'
          ..invalidates = true;
    ctx.addDiag(diag, element);
  }

  static void _reportDuplicates(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, int> counts,
  ) {
    for (final entry in counts.entries) {
      if (entry.value < 2) continue;
      _reportDuplicateType(ctx, element, entry.key);
    }
  }

  static void _reportDuplicateType(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String typeId,
  ) {
    for (final child in element.children) {
      if (child.typeId != typeId) continue;
      final diag =
          ShareProtocolDiagnostic(child.path, 'duplicate', <String>[
              'd',
              's',
              'c',
            ])
            ..type = typeId
            ..invalidates = true;
      ctx.addDiag(diag, child);
      element.diagnostics.add(diag);
    }
  }

  static void _checkRelations(
    ShareReadContext ctx,
    ShareProtocolElement parent,
    ShareProtocolElement child,
  ) {
    final spec = ShareProtocolSchema.type(child.typeId);
    if (spec == null) return;
    final parentId = parent.data['id'];
    final appliesTo = spec.appliesToDifficultyId;
    if (appliesTo != null && parentId != appliesTo) {
      _addRelationConflict(ctx, child, 'id');
    }
    final mode = spec.requiredMode;
    if (mode != null && parent.data['m'] != mode) {
      _addRelationConflict(ctx, child, 'm');
    }
  }

  static void _addRelationConflict(
    ShareReadContext ctx,
    ShareProtocolElement child,
    String field,
  ) {
    final diag =
        ShareProtocolDiagnostic(child.path, 'conflict', <String>['d', 's', 'c'])
          ..field = field
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, child);
  }
}
