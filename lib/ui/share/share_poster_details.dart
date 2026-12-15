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
