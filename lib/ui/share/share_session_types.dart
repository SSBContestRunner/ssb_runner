import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/platform/share/share_port.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';

/// Poster language choices supported by both the desktop dialog and
/// `s.ssbrunner.com`.
enum SharePosterLanguage {
  simplifiedChinese(
    'zh-Hans',
    '简中',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
  ),
  traditionalChinese(
    'zh-Hant',
    '繁中',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ),
  english('en', 'EN', Locale('en')),
  japanese('ja', '日本語', Locale('ja'));

  new(this.payloadId, this.shortLabel, this.locale);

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

/// Platform actions the share dialog exposes; defaults target the real
/// clipboard and file pickers, tests inject their own.
class ShareSessionActions {
  const new({
    this.copyPng = copyPngToClipboard,
    this.savePng = savePngFile,
    this.copyText = _copyTextToClipboard,
  });

  /// Copies the rendered poster PNG (desktop clipboard / web download).
  final Future<ShareCopyStatus> Function(Uint8List bytes) copyPng;

  /// Saves the rendered poster PNG through the platform file picker.
  final Future<ShareSaveResult?> Function({
    required String suggestedName,
    required Uint8List bytes,
  })
  savePng;

  /// Copies plain text (battle report, share link, challenge token).
  final Future<void> Function(String text) copyText;

  static Future<void> _copyTextToClipboard(String text) =>
      Clipboard.setData(ClipboardData(text: text));
}

/// The session facts the poster and every share link are built from.
class ShareSessionInfo {
  const new({required this.review, this.stationCallsign, this.shareBaseUrl});

  final TrainingRunReview review;
  final String? stationCallsign;
  final String? shareBaseUrl;
}

/// What the poster preview pane renders and the callbacks it fires.
typedef SharePreviewProps = ({
  SharePosterPainter painter,
  SharePosterTheme theme,
  SharePosterLanguage language,
  bool hideCallsign,
  bool hasChallenge,
  bool showChallenge,
  ValueChanged<SharePosterTheme> onThemeChanged,
  ValueChanged<SharePosterLanguage> onLanguageChanged,
  ValueChanged<bool> onHideCallsignChanged,
  ValueChanged<bool> onShowChallengeChanged,
});

/// The five sharing actions and the content they operate on.
typedef ShareActionsProps = ({
  SharePayload payload,
  String report,
  String? shareBaseUrl,
  bool exporting,
  VoidCallback onCopyImage,
  VoidCallback onSavePng,
  VoidCallback onCopyReport,
  VoidCallback onCopyLink,
  VoidCallback onCopyToken,
});
