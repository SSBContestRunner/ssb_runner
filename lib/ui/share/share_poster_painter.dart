import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';

/// Which poster skin to render. Independent of the app theme so the light
/// variant keeps its contrast in the dark UI (and vice versa).
enum SharePosterTheme { light, dark }

/// Localized labels used by the poster. Kept as plain values so the painter can
/// run off-screen without a `BuildContext`.
class SharePosterStrings {
  const new({
    required this.operator,
    required this.anonymousOperator,
    required this.score,
    required this.rate,
    required this.accuracy,
    required this.duration,
    required this.qsos,
    required this.details,
    required this.callsignErrors,
    required this.exchangeErrors,
    required this.duplicates,
    required this.paused,
    required this.seed,
    required this.endedEarly,
    required this.endedCompleted,
    required this.endedPool,
    required this.endedReplay,
    required this.scanPrompt,
    required this.scanBody,
    required this.challengeTitle,
    required this.anonymous,
    required this.contest,
    required this.mode,
    required this.difficulty,
    required this.accent,
    required this.wonBy,
    required this.tie,
    required this.behindBy,
  });

  factory from(AppLocalizations l10n) => SharePosterStrings(
    operator: l10n.sharePosterOperator,
    anonymousOperator: l10n.sharePosterAnonymousOperator,
    score: l10n.sharePosterScore,
    rate: l10n.sharePosterRate,
    accuracy: l10n.sharePosterAccuracy,
    duration: l10n.sharePosterDuration,
    qsos: l10n.sharePosterQsos,
    details: l10n.sharePosterDetails,
    callsignErrors: l10n.sharePosterCallsignErrors,
    exchangeErrors: l10n.sharePosterExchangeErrors,
    duplicates: l10n.sharePosterDuplicates,
    paused: l10n.sharePosterPaused,
    seed: l10n.sharePosterSeed,
    endedEarly: l10n.sharePosterEndedEarly,
    endedCompleted: l10n.sharePosterEndedCompleted,
    endedPool: l10n.sharePosterEndedPool,
    endedReplay: l10n.sharePosterEndedReplay,
    scanPrompt: l10n.sharePosterScanPrompt,
    scanBody: l10n.sharePosterScanBody,
    challengeTitle: l10n.challengeVsTitle,
    anonymous: l10n.challengeAnonymous,
    contest: l10n.settingsContest,
    mode: l10n.trainingModeFieldLabel,
    difficulty: l10n.difficultyFieldLabel,
    accent: l10n.incomingAccentFieldLabel,
    wonBy: l10n.challengeVsWin,
    tie: l10n.challengeVsTie,
    behindBy: l10n.challengeVsBehind,
  );

  final String operator;
  final String anonymousOperator;
  final String score;
  final String rate;
  final String accuracy;
  final String duration;
  final String qsos;
  final String details;
  final String callsignErrors;
  final String exchangeErrors;
  final String duplicates;
  final String paused;
  final String seed;
  final String endedEarly;
  final String endedCompleted;
  final String endedPool;
  final String endedReplay;
  final String scanPrompt;
  final String scanBody;
  final String challengeTitle;
  final String anonymous;
  final String contest;
  final String mode;
  final String difficulty;
  final String accent;
  final String Function(int points) wonBy;
  final String tie;
  final String Function(int points) behindBy;
}

/// Builds the localized mode/difficulty/accent lookup maps for [SharePosterPainter].
Map<String, String> shareModeLabels(AppLocalizations l10n) => {
  for (final mode in TrainingMode.values)
    mode.id: l10n.trainingModeLabelById(mode.id),
};

Map<String, String> shareDifficultyLabels(AppLocalizations l10n) => {
  for (final difficulty in TrainingDifficulty.values)
    difficulty.id: l10n.trainingDifficultyLabelById(difficulty.id),
};

Map<String, String> shareAccentLabels(AppLocalizations l10n) => {
  for (final accent in IncomingAccent.values)
    accent.id: l10n.incomingAccentLabel(accent),
};

/// Renders the 3:4 portrait poster (design §4).
///
/// The layout is authored in a 360 x 480 logical coordinate space and exported
/// at 3x (1080 x 1440) so the same numbers can be mirrored by the landing page
/// canvas renderer. Colours follow the Clear Sky palette.
class SharePosterPainter extends CustomPainter {
  new({
    required this.payload,
    required this.strings,
    required this.theme,
    required this.showChallenge,
    required this.fontScript,
    required this.modeLabels,
    required this.difficultyLabels,
    required this.accentLabels,
    this.shareBaseUrl,
  });

  /// Logical layout size, shared with the landing page renderer.
  static const double logicalWidth = 360;
  static const double logicalHeight = 480;

  /// Output scale: 360 x 480 logical -> 1080 x 1440 pixels.
  static const double exportScale = 3;
  static const double posterWidth = logicalWidth * exportScale;
  static const double posterHeight = logicalHeight * exportScale;

  /// Brand domain printed on the poster footer.
  static const String displayHost = 'ssbrunner.com';

  final SharePayload payload;
  final SharePosterStrings strings;
  final SharePosterTheme theme;
  final bool showChallenge;

  /// Which bundled CJK family the poster text should use.
  final AppFontScript fontScript;

  /// Localized labels for the payload ids.
  final Map<String, String> modeLabels;
  final Map<String, String> difficultyLabels;
  final Map<String, String> accentLabels;
  final String? shareBaseUrl;

  bool get _dark => theme == SharePosterTheme.dark;

  // Clear Sky light and dark palettes (design §4.1).
  Color get _backgroundTop =>
      _dark ? const Color(0xFF070F1C) : const Color(0xFFF4F8FE);
  Color get _backgroundBottom =>
      _dark ? const Color(0xFF111E32) : const Color(0xFFE6F0FC);
  Color get _surface =>
      _dark ? const Color(0xFF16253C) : const Color(0xFFFFFFFF);
  Color get _text => _dark ? const Color(0xFFE4ECF9) : const Color(0xFF182030);
  Color get _secondary =>
      _dark ? const Color(0xFFB6C7DD) : const Color(0xFF4D5E73);
  Color get _accent =>
      _dark ? const Color(0xFFA7CCFF) : const Color(0xFF0059BA);
  Color get _accentCool =>
      _dark ? const Color(0xFF6FD3ED) : const Color(0xFF0059BA);
  Color get _success =>
      _dark ? const Color(0xFF6FDFAC) : const Color(0xFF177D4B);
  Color get _error => _dark ? const Color(0xFFFFB4AB) : const Color(0xFFBA1A1A);
  Color get _hairline =>
      _dark ? const Color(0x33FFFFFF) : const Color(0x1A102A3A);

  String get _cjkFamily => switch (fontScript) {
    AppFontScript.japanese => japaneseCjkFontFamily,
    AppFontScript.simplifiedChinese => cjkFontFamily,
    AppFontScript.traditionalChinese => traditionalCjkFontFamily,
    AppFontScript.latin => qsoFontFamily,
  };

  bool get _needsCjk => fontScript != AppFontScript.latin;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / logicalWidth, size.height / logicalHeight);

    _paintBackground(canvas);
    _paintTopBar(canvas);

    var y = 72.0;
    final target = payload.challengeTarget;
    if (showChallenge && target != null) {
      _paintVsStrip(canvas, target, y);
      y += 29.33;
    }

    _paintChips(canvas, y);
    y += 22.67;

    _paintScore(canvas, y);
    y += 77.33;

    _paintMetricGrid(canvas, y);
    y += 97.33;

    _paintDetails(canvas, y);
    _paintFooter(canvas);
    canvas.restore();
  }

  void _paintBackground(Canvas canvas) {
    const rect = Rect.fromLTWH(0, 0, logicalWidth, logicalHeight);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
          _backgroundTop,
          _backgroundBottom,
        ]),
    );

    // Frequency-scale tick texture along the very top edge.
    final tickPaint = Paint()..color = _accent.withValues(alpha: 0.28);
    for (var i = 0; i < 54; i++) {
      final x = 21.33 + i * 6;
      final tickHeight = i % 6 == 0 ? 4.0 : 2.0;
      canvas.drawRect(Rect.fromLTWH(x, 0, 0.83, tickHeight), tickPaint);
    }
  }

  void _paintTopBar(Canvas canvas) {
    final markRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(21.33, 17.33, 25.33, 25.33),
      const Radius.circular(6.67),
    );
    canvas.drawRRect(
      markRect,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(21.33, 17.33),
          const Offset(46.67, 42.67),
          [_accent, _accentCool],
        ),
    );
    final barPaint = Paint()..color = Colors.white.withValues(alpha: 0.94);
    for (var i = 0; i < 4; i++) {
      final barHeight = [6.0, 11.33, 8.67, 13.33][i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(26 + i * 4.0, 30 - barHeight / 2, 1.67, barHeight),
          const Radius.circular(0.83),
        ),
        barPaint,
      );
    }

    _drawText(
      canvas,
      'SSB RUNNER',
      at: const Offset(53.33, 17.33),
      size: 11.33,
      weight: FontWeight.w700,
      color: _text,
      family: qsoFontFamily,
      letterSpacing: 0.4,
      maxWidth: 140,
    );

    final operatorName = payload.callsign ?? strings.anonymousOperator;
    _drawText(
      canvas,
      '${strings.operator}: $operatorName',
      at: const Offset(53.33, 33.33),
      size: 7.33,
      color: _secondary,
      maxWidth: 285.34,
    );

    _drawText(
      canvas,
      _utcStamp(payload.endedAtUtc),
      at: const Offset(190, 19.5),
      size: 7.33,
      color: _secondary,
      family: qsoFontFamily,
      maxWidth: logicalWidth - 21.33 - 190,
      align: TextAlign.right,
      tabular: true,
    );

    canvas.drawRect(
      const Rect.fromLTWH(21.33, 57.33, logicalWidth - 42.67, 0.33),
      Paint()..color = _hairline,
    );
  }

  void _paintVsStrip(Canvas canvas, ChallengeTarget target, double y) {
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(21.33, y, logicalWidth - 42.67, 21.33),
      const Radius.circular(4.67),
    );
    final delta = payload.score - target.score;
    final badgeColor = delta > 0
        ? _success
        : delta < 0
        ? _secondary
        : _accent;
    canvas
      ..drawRRect(
        rect,
        Paint()..color = _surface.withValues(alpha: _dark ? 0.92 : 1.0),
      )
      ..drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.4
          ..color = badgeColor.withValues(alpha: 0.35),
      );

    final result = delta > 0
        ? strings.wonBy(delta)
        : delta < 0
        ? strings.behindBy(-delta)
        : strings.tie;
    final opponent = target.challengerCallsign ?? strings.anonymous;
    _drawText(
      canvas,
      'VS $opponent · $result',
      at: Offset(29.33, y + 5.33),
      size: 8,
      weight: FontWeight.w600,
      color: badgeColor,
      maxWidth: logicalWidth - 58.67,
    );
  }

  void _paintChips(Canvas canvas, double y) {
    final definition = ContestRegistry.byIdOrNull(payload.contestId);
    final chips = <String>[
      definition?.name ?? payload.contestId,
      _modeLabel(payload.modeId),
      _difficultyLabel(payload.difficultyId),
      _accentLabel(payload.accentId),
    ];
    var x = 21.33;
    for (final chip in chips) {
      final width = _measure(chip, 6.67, maxWidth: 100) + 10;
      if (x + width > logicalWidth - 21.33) break;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, width, 14),
        const Radius.circular(7),
      );
      canvas
        ..drawRRect(
          rect,
          Paint()..color = _surface.withValues(alpha: _dark ? 0.82 : 1.0),
        )
        ..drawRRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.33
            ..color = _hairline,
        );
      _drawText(
        canvas,
        chip,
        at: Offset(x + 5, y + 2.8),
        size: 6.67,
        color: _secondary,
        maxWidth: 93.33,
      );
      x += width + 4;
    }
  }

  void _paintScore(Canvas canvas, double y) {
    _drawText(
      canvas,
      strings.score,
      at: Offset(21.33, y),
      size: 7.33,
      color: _secondary,
      letterSpacing: 1,
      weight: FontWeight.w600,
      maxWidth: logicalWidth - 42.67,
      align: TextAlign.center,
    );
    _drawText(
      canvas,
      formatShareNumber(payload.score),
      at: Offset(21.33, y + 10),
      size: 44,
      color: _accent,
      family: qsoFontFamily,
      weight: FontWeight.w700,
      maxWidth: logicalWidth - 42.67,
      align: TextAlign.center,
      tabular: true,
    );
  }

  void _paintMetricGrid(Canvas canvas, double y) {
    const gap = 10.67;
    const width = (logicalWidth - 42.67 - gap) / 2;
    final cards = <(String, String)>[
      (strings.qsos, formatShareNumber(payload.qsoCount)),
      (strings.rate, '${payload.qsosPerHour.toStringAsFixed(1)}/h'),
      (strings.accuracy, '${(payload.accuracy * 100).toStringAsFixed(1)}%'),
      (strings.duration, formatShareDuration(payload.effectiveDurationSeconds)),
    ];
    for (var i = 0; i < cards.length; i++) {
      final left = 21.33 + (i.isEven ? 0 : width + gap);
      final top = y + (i < 2 ? 0 : 49.33);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, width, 40),
        const Radius.circular(5.33),
      );
      canvas
        ..drawRRect(
          rect,
          Paint()..color = _surface.withValues(alpha: _dark ? 0.9 : 1.0),
        )
        ..drawRRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.33
            ..color = _hairline,
        );
      _drawText(
        canvas,
        cards[i].$1,
        at: Offset(left + 7.33, top + 6),
        size: 6.33,
        color: _secondary,
        maxWidth: width - 14.67,
      );
      _drawText(
        canvas,
        cards[i].$2,
        at: Offset(left + 7.33, top + 16),
        size: 15.33,
        weight: FontWeight.w700,
        color: _text,
        family: qsoFontFamily,
        maxWidth: width - 14.67,
        tabular: true,
      );
    }
  }

  void _paintDetails(Canvas canvas, double y) {
    canvas.drawRect(
      Rect.fromLTWH(21.33, y, logicalWidth - 42.67, 0.33),
      Paint()..color = _hairline,
    );
    _drawText(
      canvas,
      strings.details,
      at: Offset(21.33, y + 6),
      size: 6.33,
      color: _secondary,
      letterSpacing: 0.47,
      weight: FontWeight.w600,
      maxWidth: logicalWidth - 42.67,
    );

    final hasErrors = payload.callsignErrors > 0 || payload.exchangeErrors > 0;
    final errorLine =
        '${strings.callsignErrors} ${payload.callsignErrors}   ·   '
        '${strings.exchangeErrors} ${payload.exchangeErrors}   ·   '
        '${strings.duplicates} ${payload.duplicateCount}';
    _drawText(
      canvas,
      errorLine,
      at: Offset(21.33, y + 16),
      size: 7.33,
      color: hasErrors ? _error : _text,
      maxWidth: logicalWidth - 42.67,
      tabular: true,
    );

    final pauseLine =
        '${strings.paused} ${payload.pauseCount}'
        '${payload.pausedSeconds > 0 ? ' (${formatShareDuration(payload.pausedSeconds)})' : ''}'
        '   ·   ${_endReasonLabel()}';
    _drawText(
      canvas,
      pauseLine,
      at: Offset(21.33, y + 27.33),
      size: 7.33,
      color: _text,
      maxWidth: logicalWidth - 42.67,
      tabular: true,
    );

    _drawText(
      canvas,
      '${strings.seed} #${payload.questionSeed}'
      '${payload.appVersion == null ? '' : '   ·   v${payload.appVersion}'}',
      at: Offset(21.33, y + 38.67),
      size: 6.33,
      color: _secondary,
      family: qsoFontFamily,
      maxWidth: logicalWidth - 42.67,
      tabular: true,
    );
  }

  void _paintFooter(Canvas canvas) {
    const qrSize = 56.0;
    const qrRight = 21.33;
    const qrLeft = logicalWidth - qrRight - qrSize;
    const qrTop = logicalHeight - 21.33 - qrSize;

    canvas.drawRect(
      const Rect.fromLTWH(21.33, qrTop - 8.67, logicalWidth - 42.67, 0.33),
      Paint()..color = _hairline,
    );

    _drawText(
      canvas,
      strings.scanPrompt,
      at: const Offset(21.33, qrTop + 1),
      size: 10,
      weight: FontWeight.w700,
      color: _text,
      maxWidth: qrLeft - 32,
    );
    _drawText(
      canvas,
      strings.scanBody,
      at: const Offset(21.33, qrTop + 16),
      size: 7,
      color: _secondary,
      maxWidth: qrLeft - 32,
      maxLines: 2,
    );
    _drawText(
      canvas,
      displayHost,
      at: const Offset(21.33, qrTop + 40),
      size: 8,
      color: _accent,
      family: qsoFontFamily,
      weight: FontWeight.w600,
      maxWidth: qrLeft - 32,
    );

    // Poster bottom QR code points to the Friend Challenge View (no `&m=save`),
    // so scanning from Moments / group chat opens the challenge action card.
    paintQrCode(
      canvas,
      data: payload.shareUrl(baseUrl: shareBaseUrl),
      rect: const Rect.fromLTWH(qrLeft, qrTop, qrSize, qrSize),
    );
  }

  double _measure(String text, double size, {required double maxWidth}) {
    final painter = _painter(text, size, FontWeight.w400, _secondary)
      ..layout(maxWidth: maxWidth);
    return painter.width;
  }

  void _drawText(
    Canvas canvas,
    String text, {
    required Offset at,
    required double size,
    required Color color,
    double maxWidth = logicalWidth,
    FontWeight weight = FontWeight.w400,
    double? letterSpacing,
    TextAlign align = TextAlign.left,
    String? family,
    bool tabular = false,
    int maxLines = 1,
  }) {
    _painter(
        text,
        size,
        weight,
        color,
        letterSpacing: letterSpacing,
        align: align,
        family: family,
        tabular: tabular,
        maxLines: maxLines,
      )
      ..layout(
        minWidth: align == TextAlign.left ? 0 : maxWidth,
        maxWidth: maxWidth,
      )
      ..paint(canvas, at);
  }

  TextPainter _painter(
    String text,
    double size,
    FontWeight weight,
    Color color, {
    double? letterSpacing,
    TextAlign align = TextAlign.left,
    String? family,
    bool tabular = false,
    int maxLines = 1,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
        fontFamily: family ?? (_needsCjk ? _cjkFamily : qsoFontFamily),
        fontFamilyFallback: _needsCjk ? const [qsoFontFamily] : null,
        fontFeatures: tabular ? const [ui.FontFeature.tabularFigures()] : null,
        height: 1.25,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
    maxLines: maxLines,
    ellipsis: '…',
  );

  String _modeLabel(String id) => modeLabels[id] ?? id;
  String _difficultyLabel(String id) => difficultyLabels[id] ?? id;
  String _accentLabel(String id) => accentLabels[id] ?? id;

  String _endReasonLabel() => switch (payload.endReason) {
    ShareEndReason.timer => strings.endedCompleted,
    ShareEndReason.callsignPoolExhausted => strings.endedPool,
    ShareEndReason.replayCompleted => strings.endedReplay,
    ShareEndReason.stopped => strings.endedEarly,
    null => strings.endedCompleted,
  };

  /// Renders the poster to PNG bytes (1080 x 1440).
  Future<Uint8List> renderPng() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paint(canvas, const Size(posterWidth, posterHeight));
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      posterWidth.toInt(),
      posterHeight.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  }

  @override
  bool shouldRepaint(covariant SharePosterPainter old) =>
      old.payload.token != payload.token ||
      old.theme != theme ||
      old.showChallenge != showChallenge ||
      old.fontScript != fontScript ||
      old.strings.score != strings.score ||
      old.modeLabels != modeLabels ||
      old.difficultyLabels != difficultyLabels ||
      old.accentLabels != accentLabels ||
      old.shareBaseUrl != shareBaseUrl;
}

/// Draws a high-contrast QR code with a 4-module white quiet zone.
void paintQrCode(
  Canvas canvas, {
  required String data,
  required Rect rect,
  double cornerRadius = 5.33,
}) {
  final code = QrCode.fromData(
    data: data,
    errorCorrectLevel: QrErrorCorrectLevel.L,
  );
  final image = QrImage(code);
  const quiet = 4;
  final modules = image.moduleCount + quiet * 2;
  final module = rect.width / modules;

  canvas.drawRRect(
    RRect.fromRectAndRadius(rect, Radius.circular(cornerRadius)),
    Paint()..color = Colors.white,
  );
  final darkPaint = Paint()..color = const Color(0xFF070F1C);
  for (var row = 0; row < image.moduleCount; row++) {
    for (var col = 0; col < image.moduleCount; col++) {
      if (!image.isDark(row, col)) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left + (col + quiet) * module,
          rect.top + (row + quiet) * module,
          module,
          module,
        ),
        darkPaint,
      );
    }
  }
}

/// Thousands separator used by every poster and report score (`14,280`).
String formatShareNumber(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}

/// `mm:ss` below one hour, `h:mm:ss` above.
String formatShareDuration(int seconds) {
  final total = seconds < 0 ? 0 : seconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = total % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(secs)}'
      : '${two(minutes)}:${two(secs)}';
}

String _utcStamp(DateTime value) {
  final utc = value.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)}Z';
}
