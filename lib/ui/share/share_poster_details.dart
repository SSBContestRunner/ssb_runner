part of 'share_poster_painter.dart';

void _paintDetails(SharePosterPainter painter, Canvas canvas, double y) {
  final strings = painter.strings;
  canvas.drawRect(
    Rect.fromLTWH(21.33, y, SharePosterPainter.logicalWidth - 42.67, 0.33),
    Paint()..color = painter._hairline,
  );
  _drawText(
    painter,
    canvas,
    strings.details,
    _PosterText(
        at: Offset(21.33, y + 6),
        size: 6.33,
        color: painter._secondary,
        maxWidth: SharePosterPainter.logicalWidth - 42.67,
      )
      ..letterSpacing = 0.47
      ..weight = FontWeight.w600,
  );
  _paintErrorLine(painter, canvas, y);
  _paintPauseLine(painter, canvas, y);
  _paintSeedLine(painter, canvas, y);
}

void _paintErrorLine(SharePosterPainter painter, Canvas canvas, double y) {
  final payload = painter.payload;
  final strings = painter.strings;
  final hasErrors = payload.callsignErrors > 0 || payload.exchangeErrors > 0;
  final errorLine =
      '${strings.callsignErrors} ${payload.callsignErrors}   ·   '
      '${strings.exchangeErrors} ${payload.exchangeErrors}   ·   '
      '${strings.duplicates} ${payload.duplicateCount}';
  _drawText(
    painter,
    canvas,
    errorLine,
    _PosterText(
      at: Offset(21.33, y + 16),
      size: 7.33,
      color: hasErrors ? painter._error : painter._text,
      maxWidth: SharePosterPainter.logicalWidth - 42.67,
    )..tabular = true,
  );
}

void _paintPauseLine(SharePosterPainter painter, Canvas canvas, double y) {
  final payload = painter.payload;
  final strings = painter.strings;
  final pauseLine =
      '${strings.paused} ${payload.pauseCount}'
      '${payload.pausedSeconds > 0 ? ' (${formatShareDuration(payload.pausedSeconds)})' : ''}'
      '   ·   ${_endReasonLabel(painter)}';
  _drawText(
    painter,
    canvas,
    pauseLine,
    _PosterText(
      at: Offset(21.33, y + 27.33),
      size: 7.33,
      color: painter._text,
      maxWidth: SharePosterPainter.logicalWidth - 42.67,
    )..tabular = true,
  );
}

void _paintSeedLine(SharePosterPainter painter, Canvas canvas, double y) {
  final payload = painter.payload;
  final appVersion = payload.appVersion;
  _drawText(
    painter,
    canvas,
    '${painter.strings.seed} #${payload.questionSeed}'
    '${appVersion == null ? '' : '   ·   v$appVersion'}',
    _PosterText(
      at: Offset(21.33, y + 38.67),
      size: 6.33,
      color: painter._secondary,
      maxWidth: SharePosterPainter.logicalWidth - 42.67,
    )..tabular = true,
  );
}

String _endReasonLabel(SharePosterPainter painter) {
  final strings = painter.strings;
  return switch (painter.payload.endReason) {
    ShareEndReason.timer => strings.endedCompleted,
    ShareEndReason.callsignPoolExhausted => strings.endedPool,
    ShareEndReason.replayCompleted => strings.endedReplay,
    ShareEndReason.stopped => strings.endedEarly,
    null => strings.endedCompleted,
  };
}

void _paintFooter(SharePosterPainter painter, Canvas canvas) {
  const qrSize = 56.0;
  const qrRight = 21.33;
  const qrLeft = SharePosterPainter.logicalWidth - qrRight - qrSize;
  const qrTop = SharePosterPainter.logicalHeight - 21.33 - qrSize;

  canvas.drawRect(
    const Rect.fromLTWH(
      21.33,
      qrTop - 8.67,
      SharePosterPainter.logicalWidth - 42.67,
      0.33,
    ),
    Paint()..color = painter._hairline,
  );

  _paintFooterLabels(painter, canvas, (
    left: 21.33,
    top: qrTop,
    maxWidth: qrLeft - 32,
  ));

  // Poster bottom QR code points to the Friend Challenge View (no `&m=save`),
  // so scanning from Moments / group chat opens the challenge action card.
  paintQrCode(
    canvas,
    data: painter.payload.shareUrl(baseUrl: painter.shareBaseUrl),
    rect: const Rect.fromLTWH(qrLeft, qrTop, qrSize, qrSize),
  );
}

void _paintFooterLabels(
  SharePosterPainter painter,
  Canvas canvas,
  ({double left, double top, double maxWidth}) box,
) {
  final strings = painter.strings;
  _drawText(
    painter,
    canvas,
    strings.scanPrompt,
    _PosterText(
      at: Offset(box.left, box.top + 1),
      size: 10,
      color: painter._text,
      maxWidth: box.maxWidth,
    )..weight = FontWeight.w700,
  );
  _drawText(
    painter,
    canvas,
    strings.scanBody,
    _PosterText(
      at: Offset(box.left, box.top + 16),
      size: 7,
      color: painter._secondary,
      maxWidth: box.maxWidth,
    )..maxLines = 2,
  );
  _drawText(
    painter,
    canvas,
    SharePosterPainter.displayHost,
    _PosterText(
      at: Offset(box.left, box.top + 40),
      size: 8,
      color: painter._accent,
      maxWidth: box.maxWidth,
    )..weight = FontWeight.w600,
  );
}

void _paintScore(SharePosterPainter painter, Canvas canvas, double y) {
  final strings = painter.strings;
  _drawText(
    painter,
    canvas,
    strings.score,
    _PosterText(
        at: Offset(21.33, y),
        size: 7.33,
        color: painter._secondary,
        maxWidth: SharePosterPainter.logicalWidth - 42.67,
      )
      ..letterSpacing = 1
      ..weight = FontWeight.w600
      ..align = TextAlign.center,
  );
  _drawText(
    painter,
    canvas,
    formatShareNumber(painter.payload.score),
    _PosterText(
        at: Offset(21.33, y + 10),
        size: 44,
        color: painter._accent,
        maxWidth: SharePosterPainter.logicalWidth - 42.67,
      )
      ..weight = FontWeight.w700
      ..align = TextAlign.center
      ..tabular = true,
  );
}

void _paintMetricGrid(SharePosterPainter painter, Canvas canvas, double y) {
  final payload = painter.payload;
  final strings = painter.strings;
  const gap = 10.67;
  const width = (SharePosterPainter.logicalWidth - 42.67 - gap) / 2;
  final cards = <(String, String)>[
    (strings.qsos, formatShareNumber(payload.qsoCount)),
    (strings.rate, '${payload.qsosPerHour.toStringAsFixed(1)}/h'),
    (strings.accuracy, '${(payload.accuracy * 100).toStringAsFixed(1)}%'),
    (strings.duration, formatShareDuration(payload.effectiveDurationSeconds)),
  ];
  for (var i = 0; i < cards.length; i++) {
    final left = 21.33 + (i.isEven ? 0 : width + gap);
    final top = y + (i < 2 ? 0 : 49.33);
    _paintMetricCard(painter, canvas, cards[i], (
      left: left,
      top: top,
      width: width,
    ));
  }
}

/// One metric card: the label above its value.
void _paintMetricCard(
  SharePosterPainter painter,
  Canvas canvas,
  (String, String) card,
  ({double left, double top, double width}) box,
) {
  final rect = RRect.fromRectAndRadius(
    Rect.fromLTWH(box.left, box.top, box.width, 40),
    const Radius.circular(5.33),
  );
  canvas
    ..drawRRect(
      rect,
      Paint()
        ..color = painter._surface.withValues(alpha: painter._dark ? 0.9 : 1.0),
    )
    ..drawRRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.33
        ..color = painter._hairline,
    );
  _drawText(
    painter,
    canvas,
    card.$1,
    _PosterText(
      at: Offset(box.left + 7.33, box.top + 6),
      size: 6.33,
      color: painter._secondary,
      maxWidth: box.width - 14.67,
    ),
  );
  _drawText(
    painter,
    canvas,
    card.$2,
    _PosterText(
        at: Offset(box.left + 7.33, box.top + 16),
        size: 15.33,
        color: painter._text,
        maxWidth: box.width - 14.67,
      )
      ..weight = FontWeight.w700
      ..tabular = true,
  );
}

String _difficultyLabel(SharePayload payload, SharePosterStrings strings) {
  if (payload.difficultyId == 'custom') {
    final source = payload.difficultySnapshot?.config.sourcePresetId;
    if (source != null) {
      return strings.customFrom(strings.difficultyLabels[source] ?? source);
    }
  }
  return strings.difficultyLabels[payload.difficultyId] ?? payload.difficultyId;
}
