import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/share/share_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/share/share_poster_strings.dart';
import 'package:ssb_runner/ui/share/share_session_body.dart';
import 'package:ssb_runner/ui/share/share_session_types.dart';
import 'package:ssb_runner/ui/share/share_text_report.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';
import 'package:toastification/toastification.dart';

Future<void> showShareSessionDialog(
  BuildContext context, {
  required TrainingRunReview review,
  AppSettings? settings,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => ShareSessionDialog(
      session: ShareSessionInfo(
        review: review,
        stationCallsign: settings?.stationCallsign,
      ),
    ),
  );
}

/// Unified post-session share modal (design §5.2).
///
/// Renders a live 3:4 portrait poster on the left and offers all five sharing
/// methods on the right: WeChat QR scan-to-save, Copy PNG, Save PNG, Copy text
/// battle report, and Copy challenge link / token.
class ShareSessionDialog extends StatefulWidget {
  const new({
    super.key,
    required this.session,
    this.actions = const ShareSessionActions(),
  });

  final ShareSessionInfo session;
  final ShareSessionActions actions;

  @override
  State<ShareSessionDialog> createState() => _ShareSessionDialogState();
}

class _ShareSessionDialogState extends State<ShareSessionDialog> {
  late SharePosterTheme _theme;
  late SharePosterLanguage _language;
  bool _hideCallsign = false;
  bool _showChallenge = true;
  bool _initialized = false;
  bool _exporting = false;
  SharePosterLogo? _posterLogo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _theme = Theme.of(context).brightness == Brightness.dark
        ? SharePosterTheme.dark
        : SharePosterTheme.light;
    _language = SharePosterLanguage.fromLocale(Localizations.localeOf(context));
    unawaited(_ensurePosterFonts(_language));
    unawaited(_ensurePosterLogo());
  }

  Future<void> _ensurePosterLogo() async {
    final logo = await tryLoadSharePosterLogo();
    if (mounted && logo != null) {
      setState(() => _posterLogo = logo);
    }
  }

  Future<void> _ensurePosterFonts(SharePosterLanguage language) async {
    await loadAppFontsForLocale(language.locale);
    if (mounted) {
      setState(() {});
    }
  }

  SharePayload _buildPayload() => SharePayload.fromReview(
    widget.session.review,
    preferences: SharePreferences(
      languageId: _language.payloadId,
      themeId: _theme == SharePosterTheme.dark ? 'd' : 'l',
      includeCallsign: !_hideCallsign,
      includeChallengeTarget: _showChallenge,
    ),
    stationCallsign: widget.session.stationCallsign,
  );

  SharePosterPainter _buildPainter(SharePayload payload) => SharePosterPainter(
    model: SharePosterModel(
      payload: payload,
      strings: SharePosterStrings(
        l10n: lookupAppLocalizations(_language.locale),
        fontScript: appFontScriptForLocale(_language.locale),
      ),
      showChallenge: _showChallenge,
    ),
    style: SharePosterStyle(
      theme: _theme,
      shareBaseUrl: widget.session.shareBaseUrl,
    ),
    logo: _posterLogo?.image,
  );

  Future<void> _copyImage(SharePayload payload) async {
    if (_exporting) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _exporting = true);
    try {
      await _exportImage(payload, l10n);
    } on Object catch (_) {
      if (mounted) {
        _showToast(l10n.shareCopyImageFailed, ToastificationType.warning);
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<void> _exportImage(SharePayload payload, AppLocalizations l10n) async {
    await loadAppFontsForLocale(_language.locale);
    final bytes = await _buildPainter(payload).renderPng();
    final status = await widget.actions.copyPng(bytes);
    if (!mounted) return;
    final result = switch (status) {
      ShareCopyStatus.copied => (
        l10n.shareCopyImageSuccess,
        ToastificationType.success,
      ),
      ShareCopyStatus.unsupported => (
        l10n.shareCopyImageUnavailable,
        ToastificationType.warning,
      ),
      ShareCopyStatus.failed => (
        l10n.shareCopyImageFailed,
        ToastificationType.warning,
      ),
    };
    _showToast(result.$1, result.$2);
  }

  Future<void> _savePng(SharePayload payload) async {
    if (_exporting) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _exporting = true);
    try {
      await loadAppFontsForLocale(_language.locale);
      final bytes = await _buildPainter(payload).renderPng();
      final fileName =
          'ssb-runner-${payload.contestId.toLowerCase()}-${payload.questionSeed}.png';
      final result = await widget.actions.savePng(
        suggestedName: fileName,
        bytes: bytes,
      );
      if (!mounted || result == null) return;
      _showToast(
        l10n.shareSaveSuccess(result.displayName),
        ToastificationType.success,
      );
    } on Object catch (_) {
      if (mounted) {
        _showToast(l10n.shareSaveFailed, ToastificationType.warning);
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<void> _copyText(String value, String toastMessage) async {
    await widget.actions.copyText(value);
    if (!mounted) return;
    _showToast(toastMessage, ToastificationType.success);
  }

  void _showToast(String message, ToastificationType type) {
    toastification.show(
      title: Text(message),
      autoCloseDuration: const Duration(seconds: 4),
      type: type,
      style: ToastificationStyle.fillColored,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final payload = _buildPayload();
    final report = buildShareTextReport(
      payload,
      lookupAppLocalizations(_language.locale),
      baseUrl: widget.session.shareBaseUrl,
    );

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, l10n),
              const SizedBox(height: 12),
              Flexible(child: _buildBody(payload, report, l10n)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AppLocalizations l10n) => Row(
    children: [
      Expanded(
        child: Text(
          l10n.shareDialogTitle,
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      IconButton(
        tooltip: l10n.close,
        onPressed: () => Navigator.of(context).pop(),
        icon: const Icon(Icons.close),
      ),
    ],
  );

  Widget _buildBody(
    SharePayload payload,
    String report,
    AppLocalizations l10n,
  ) => ResponsiveShareBody(
    preview: (
      painter: _buildPainter(payload),
      theme: _theme,
      language: _language,
      hideCallsign: _hideCallsign,
      hasChallenge: widget.session.review.metadata.challengeTarget != null,
      showChallenge: _showChallenge,
      onThemeChanged: (next) => setState(() => _theme = next),
      onLanguageChanged: (next) {
        setState(() => _language = next);
        unawaited(_ensurePosterFonts(next));
      },
      onHideCallsignChanged: (next) => setState(() => _hideCallsign = next),
      onShowChallengeChanged: (next) => setState(() => _showChallenge = next),
    ),
    actions: (
      payload: payload,
      report: report,
      shareBaseUrl: widget.session.shareBaseUrl,
      exporting: _exporting,
      onCopyImage: () => unawaited(_copyImage(payload)),
      onSavePng: () => unawaited(_savePng(payload)),
      onCopyReport: () => unawaited(_copyText(report, l10n.shareTextCopied)),
      onCopyLink: () => unawaited(
        _copyText(
          payload.shareUrl(baseUrl: widget.session.shareBaseUrl),
          l10n.shareLinkCopied,
        ),
      ),
      onCopyToken: () =>
          unawaited(_copyText(payload.challengeToken, l10n.shareTokenCopied)),
    ),
  );
}
