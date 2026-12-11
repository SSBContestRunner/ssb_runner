import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/share/share_port.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/share/share_text_report.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';
import 'package:toastification/toastification.dart';

typedef ShareCopyPngCallback = Future<ShareCopyStatus> Function(Uint8List bytes);
typedef ShareSavePngCallback =
    Future<ShareSaveResult?> Function({
      required String suggestedName,
      required Uint8List bytes,
    });
typedef ShareCopyTextCallback = Future<void> Function(String text);

/// Poster language choices supported by both the desktop dialog and `s.ssbrunner.com`.
enum SharePosterLanguage {
  simplifiedChinese('zh-Hans', '简中', Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')),
  traditionalChinese('zh-Hant', '繁中', Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')),
  english('en', 'EN', Locale('en')),
  japanese('ja', '日本語', Locale('ja'));

  const SharePosterLanguage(this.payloadId, this.shortLabel, this.locale);

  final String payloadId;
  final String shortLabel;
  final Locale locale;

  static SharePosterLanguage fromLocale(Locale locale) {
    if (locale.languageCode == 'ja') return japanese;
    if (locale.languageCode == 'zh') {
      final traditional =
          locale.scriptCode == 'Hant' ||
          const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
      return traditional ? traditionalChinese : simplifiedChinese;
    }
    return english;
  }
}

Future<void> showShareSessionDialog(
  BuildContext context, {
  required TrainingRunReview review,
  AppSettings? settings,
}) {
  final resolvedSettings =
      settings ?? _tryReadSettings(context);
  return showDialog<void>(
    context: context,
    builder: (_) => ShareSessionDialog(
      review: review,
      stationCallsign: resolvedSettings?.stationCallsign,
    ),
  );
}

AppSettings? _tryReadSettings(BuildContext context) {
  try {
    return context.read<AppSettings>();
  } catch (_) {
    try {
      return context.read<ContestManager>().appSettings;
    } catch (_) {
      return null;
    }
  }
}

/// Unified post-session share modal (design §5.2).
///
/// Renders a live 3:4 portrait poster on the left and offers all five sharing
/// methods on the right: WeChat QR scan-to-save, Copy PNG, Save PNG, Copy text
/// battle report, and Copy challenge link / token.
class ShareSessionDialog extends StatefulWidget {
  const ShareSessionDialog({
    super.key,
    required this.review,
    this.stationCallsign,
    this.shareBaseUrl,
    this.onCopyPng = copyPngToClipboard,
    this.onSavePng = savePngFile,
    this.onCopyText = _defaultCopyText,
  });

  final TrainingRunReview review;
  final String? stationCallsign;
  final String? shareBaseUrl;
  final ShareCopyPngCallback onCopyPng;
  final ShareSavePngCallback onSavePng;
  final ShareCopyTextCallback onCopyText;

  static Future<void> _defaultCopyText(String text) =>
      Clipboard.setData(ClipboardData(text: text));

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
  }

  Future<void> _ensurePosterFonts(SharePosterLanguage language) async {
    await loadAppFontsForLocale(language.locale);
    if (mounted) {
      setState(() {});
    }
  }

  SharePayload _buildPayload() => SharePayload.fromReview(
    widget.review,
    languageId: _language.payloadId,
    themeId: _theme == SharePosterTheme.dark ? 'd' : 'l',
    includeCallsign: !_hideCallsign,
    includeChallengeTarget: _showChallenge,
    stationCallsign: widget.stationCallsign,
  );

  SharePosterPainter _buildPainter(SharePayload payload) {
    final posterL10n = lookupAppLocalizations(_language.locale);
    return SharePosterPainter(
      payload: payload,
      strings: SharePosterStrings.from(posterL10n),
      theme: _theme,
      showChallenge: _showChallenge,
      fontScript: appFontScriptForLocale(_language.locale),
      modeLabels: shareModeLabels(posterL10n),
      difficultyLabels: shareDifficultyLabels(posterL10n),
      accentLabels: shareAccentLabels(posterL10n),
      shareBaseUrl: widget.shareBaseUrl,
    );
  }

  Future<void> _copyImage(SharePayload payload) async {
    if (_exporting) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _exporting = true);
    try {
      await loadAppFontsForLocale(_language.locale);
      final bytes = await _buildPainter(payload).renderPng();
      final status = await widget.onCopyPng(bytes);
      if (!mounted) return;
      switch (status) {
        case ShareCopyStatus.copied:
          _showToast(l10n.shareCopyImageSuccess, ToastificationType.success);
        case ShareCopyStatus.unsupported:
          _showToast(
            l10n.shareCopyImageUnavailable,
            ToastificationType.warning,
          );
        case ShareCopyStatus.failed:
          _showToast(l10n.shareCopyImageFailed, ToastificationType.warning);
      }
    } catch (_) {
      if (mounted) {
        _showToast(l10n.shareCopyImageFailed, ToastificationType.warning);
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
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
      final result = await widget.onSavePng(
        suggestedName: fileName,
        bytes: bytes,
      );
      if (!mounted || result == null) return;
      _showToast(
        l10n.shareSaveSuccess(result.displayName),
        ToastificationType.success,
      );
    } catch (_) {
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
    await widget.onCopyText(value);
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
    final scheme = Theme.of(context).colorScheme;
    final payload = _buildPayload();
    final painter = _buildPainter(payload);
    final posterL10n = lookupAppLocalizations(_language.locale);
    final report = buildShareTextReport(
      payload,
      posterL10n,
      baseUrl: widget.shareBaseUrl,
    );
    final hasChallenge = widget.review.metadata.challengeTarget != null;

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
              Row(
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
              ),
              const SizedBox(height: 12),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 660;
                    final previewPane = _PosterPreviewPane(
                      painter: painter,
                      theme: _theme,
                      language: _language,
                      hideCallsign: _hideCallsign,
                      hasChallenge: hasChallenge,
                      showChallenge: _showChallenge,
                      onThemeChanged: (next) => setState(() => _theme = next),
                      onLanguageChanged: (next) {
                        setState(() => _language = next);
                        unawaited(_ensurePosterFonts(next));
                      },
                      onHideCallsignChanged: (next) =>
                          setState(() => _hideCallsign = next),
                      onShowChallengeChanged: (next) =>
                          setState(() => _showChallenge = next),
                    );
                    final actionsPane = _ShareActionsPane(
                      payload: payload,
                      report: report,
                      shareBaseUrl: widget.shareBaseUrl,
                      exporting: _exporting,
                      onCopyImage: () => _copyImage(payload),
                      onSavePng: () => _savePng(payload),
                      onCopyReport: () =>
                          _copyText(report, l10n.shareTextCopied),
                      onCopyLink: () => _copyText(
                        payload.shareUrl(baseUrl: widget.shareBaseUrl),
                        l10n.shareLinkCopied,
                      ),
                      onCopyToken: () => _copyText(
                        payload.challengeToken,
                        l10n.shareTokenCopied,
                      ),
                    );

                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 340,
                            child: SingleChildScrollView(child: previewPane),
                          ),
                          const SizedBox(width: 20),
                          VerticalDivider(width: 1, color: scheme.outlineVariant),
                          const SizedBox(width: 20),
                          Expanded(
                            child: SingleChildScrollView(child: actionsPane),
                          ),
                        ],
                      );
                    }

                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          previewPane,
                          const SizedBox(height: 16),
                          Divider(height: 1, color: scheme.outlineVariant),
                          const SizedBox(height: 16),
                          actionsPane,
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PosterPreviewPane extends StatelessWidget {
  const _PosterPreviewPane({
    required this.painter,
    required this.theme,
    required this.language,
    required this.hideCallsign,
    required this.hasChallenge,
    required this.showChallenge,
    required this.onThemeChanged,
    required this.onLanguageChanged,
    required this.onHideCallsignChanged,
    required this.onShowChallengeChanged,
  });

  final SharePosterPainter painter;
  final SharePosterTheme theme;
  final SharePosterLanguage language;
  final bool hideCallsign;
  final bool hasChallenge;
  final bool showChallenge;
  final ValueChanged<SharePosterTheme> onThemeChanged;
  final ValueChanged<SharePosterLanguage> onLanguageChanged;
  final ValueChanged<bool> onHideCallsignChanged;
  final ValueChanged<bool> onShowChallengeChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Semantics(
              label: l10n.sharePreviewSemantics,
              image: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: CustomPaint(painter: painter),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<SharePosterTheme>(
          key: const Key('shareThemeSegmented'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: SharePosterTheme.light,
              icon: const Icon(Icons.light_mode_outlined, size: 16),
              label: Text(l10n.shareThemeLight),
            ),
            ButtonSegment(
              value: SharePosterTheme.dark,
              icon: const Icon(Icons.dark_mode_outlined, size: 16),
              label: Text(l10n.shareThemeDark),
            ),
          ],
          selected: {theme},
          onSelectionChanged: (selection) => onThemeChanged(selection.first),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              l10n.shareLanguageLabel,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<SharePosterLanguage>(
                key: const Key('shareLanguageDropdown'),
                initialValue: language,
                isDense: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                items: [
                  for (final item in SharePosterLanguage.values)
                    DropdownMenuItem(value: item, child: Text(item.shortLabel)),
                ],
                onChanged: (value) {
                  if (value != null) onLanguageChanged(value);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          key: const Key('shareHideCallsignSwitch'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: hideCallsign,
          title: Text(
            l10n.shareHideCallsign,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          onChanged: onHideCallsignChanged,
        ),
        if (hasChallenge)
          SwitchListTile(
            key: const Key('shareShowChallengeSwitch'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: showChallenge,
            title: Text(
              l10n.shareShowChallenge,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            onChanged: onShowChallengeChanged,
          ),
      ],
    );
  }
}

class _ShareActionsPane extends StatelessWidget {
  const _ShareActionsPane({
    required this.payload,
    required this.report,
    required this.shareBaseUrl,
    required this.exporting,
    required this.onCopyImage,
    required this.onSavePng,
    required this.onCopyReport,
    required this.onCopyLink,
    required this.onCopyToken,
  });

  final SharePayload payload;
  final String report;
  final String? shareBaseUrl;
  final bool exporting;
  final VoidCallback onCopyImage;
  final VoidCallback onSavePng;
  final VoidCallback onCopyReport;
  final VoidCallback onCopyLink;
  final VoidCallback onCopyToken;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final saveUrl = payload.saveUrl(baseUrl: shareBaseUrl);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActionCard(
          title: l10n.shareScanTitle,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 200,
                height: 200,
                child: CustomPaint(
                  key: const Key('shareWeChatQrCode'),
                  painter: _DialogQrPainter(data: saveUrl),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  l10n.shareScanSteps,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          title: l10n.shareDesktopTitle,
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const Key('shareCopyImageButton'),
                onPressed: exporting ? null : onCopyImage,
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: Text(l10n.shareCopyImage),
              ),
              OutlinedButton.icon(
                key: const Key('shareSavePngButton'),
                onPressed: exporting ? null : onSavePng,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(l10n.shareSavePng),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          title: l10n.shareTextSectionTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: SelectableText(
                  report,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    height: 1.4,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('shareCopyTextButton'),
                    onPressed: onCopyReport,
                    icon: const Icon(Icons.article_outlined, size: 18),
                    label: Text(l10n.shareCopyText),
                  ),
                  OutlinedButton.icon(
                    key: const Key('shareCopyLinkButton'),
                    onPressed: onCopyLink,
                    icon: const Icon(Icons.link, size: 18),
                    label: Text(l10n.shareCopyLink),
                  ),
                  OutlinedButton.icon(
                    key: const Key('shareCopyTokenButton'),
                    onPressed: onCopyToken,
                    icon: const Icon(Icons.emoji_events_outlined, size: 18),
                    label: Text(l10n.shareCopyToken),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _DialogQrPainter extends CustomPainter {
  const _DialogQrPainter({required this.data});

  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    paintQrCode(
      canvas,
      data: data,
      rect: Offset.zero & size,
      cornerRadius: 8,
    );
  }

  @override
  bool shouldRepaint(covariant _DialogQrPainter old) => old.data != data;
}
