import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// Localized summary rows and operation rows for the read-only preview.
abstract final class SharePreviewRows {
  static String _summaryLabel(AppLocalizations l10n, String value) {
    return switch (value) {
      'supported' => l10n.sharePreviewSummarySupported,
      'partially_supported' => l10n.sharePreviewSummaryPartiallySupported,
      'unsupported' => l10n.sharePreviewSummaryUnsupported,
      _ => l10n.sharePreviewSummaryInvalid,
    };
  }

  static String _validityLabel(AppLocalizations l10n, String value) {
    return switch (value) {
      'verified' => l10n.sharePreviewValidityVerified,
      'unverifiable' => l10n.sharePreviewValidityUnverifiable,
      'partially_invalid' => l10n.sharePreviewValidityPartiallyInvalid,
      _ => l10n.sharePreviewValidityInvalid,
    };
  }

  static String _supportLabel(AppLocalizations l10n, String value) {
    return switch (value) {
      'full' => l10n.sharePreviewSupportFull,
      'partial' => l10n.sharePreviewSupportPartial,
      _ => l10n.sharePreviewSupportUnknown,
    };
  }

  static String _operationLabel(AppLocalizations l10n, String key) {
    return switch (key) {
      'view' => l10n.sharePreviewOperationView,
      'forward' => l10n.sharePreviewOperationForward,
      'savePoster' => l10n.sharePreviewOperationSavePoster,
      'd' => l10n.sharePreviewOperationD,
      's' => l10n.sharePreviewOperationS,
      'c' => l10n.sharePreviewOperationC,
      _ => key,
    };
  }

  static String _statusLabel(AppLocalizations l10n, String value) {
    return switch (value) {
      'available' => l10n.sharePreviewStatusAvailable,
      'not_applicable' => l10n.sharePreviewStatusNotApplicable,
      'upgrade_required' => l10n.sharePreviewStatusUpgradeRequired,
      'resource_unavailable' => l10n.sharePreviewStatusResourceUnavailable,
      'carrier_limit' => l10n.sharePreviewStatusCarrierLimit,
      'legacy_missing' => l10n.sharePreviewStatusLegacyMissing,
      'retired' => l10n.sharePreviewStatusRetired,
      'preview_only' => l10n.sharePreviewStatusPreviewOnly,
      _ => l10n.sharePreviewStatusDataError,
    };
  }

  static List<(String, String)> build(
    AppLocalizations l10n,
    ShareProtocolResult result,
  ) {
    final rows = <(String, String)>[
      (l10n.sharePreviewSummary, _summaryLabel(l10n, result.summary)),
      (l10n.sharePreviewValidity, _validityLabel(l10n, result.validity)),
      (l10n.sharePreviewSupport, _supportLabel(l10n, result.support)),
      (
        l10n.sharePreviewForwardable,
        result.canForward ? l10n.sharePreviewYes : l10n.sharePreviewNo,
      ),
    ];
    _addPrimaryRows(rows, l10n, result.display);
    _addMetaRows(rows, l10n, result.display);
    return rows;
  }

  static void _addPrimaryRows(
    List<(String, String)> rows,
    AppLocalizations l10n,
    Map<String, Object?> display,
  ) {
    if (display['operatorCallsign'] is String) {
      rows.add((
        l10n.sharePreviewOperator,
        display['operatorCallsign']! as String,
      ));
    }
    if (display['targetScore'] is int) {
      rows.add((l10n.sharePreviewTargetScore, '${display['targetScore']}'));
    }
    if (display['qso'] is int) {
      rows.add((l10n.sharePreviewQso, '${display['qso']}'));
    }
    if (display['mode'] is String) {
      rows.add((l10n.sharePreviewMode, display['mode']! as String));
    }
    if (display['difficultyId'] is String) {
      rows.add((
        l10n.sharePreviewDifficulty,
        display['difficultyId']! as String,
      ));
    }
  }

  static void _addMetaRows(
    List<(String, String)> rows,
    AppLocalizations l10n,
    Map<String, Object?> display,
  ) {
    if (display['effectCount'] is int) {
      rows.add((l10n.sharePreviewEffects, '${display['effectCount']}'));
    }
    if (display['requiresCapability'] is String) {
      rows.add((
        l10n.sharePreviewRequires,
        display['requiresCapability']! as String,
      ));
    }
    if (display['unknownTopLevelType'] is String) {
      rows.add((
        l10n.sharePreviewUnknownContent,
        display['unknownTopLevelType']! as String,
      ));
    } else if (display['unknownTopLevelCount'] is int) {
      rows.add((
        l10n.sharePreviewUnknownContent,
        '${display['unknownTopLevelCount']}',
      ));
    }
  }

  static List<(String, String)> operations(
    AppLocalizations l10n,
    ShareProtocolResult result,
  ) {
    return <(String, String)>[
      for (final entry in result.operations.entries)
        (_operationLabel(l10n, entry.key), _statusLabel(l10n, entry.value)),
    ];
  }
}
