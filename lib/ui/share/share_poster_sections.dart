part of 'share_poster_painter.dart';

void _paintBackground(SharePosterPainter painter, Canvas canvas) {
  const rect = Rect.fromLTWH(
    0,
    0,
    SharePosterPainter.logicalWidth,
    SharePosterPainter.logicalHeight,
  );
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
        painter._backgroundTop,
        painter._backgroundBottom,
      ]),
  );

  // Frequency-scale tick texture along the very top edge.
  final tickPaint = Paint()..color = painter._accent.withValues(alpha: 0.28);
  for (var i = 0; i < 54; i++) {
    final x = 21.33 + i * 6;
    final tickHeight = i % 6 == 0 ? 4.0 : 2.0;
    canvas.drawRect(Rect.fromLTWH(x, 0, 0.83, tickHeight), tickPaint);
  }
}

void _paintTopBar(SharePosterPainter painter, Canvas canvas) {
  _paintBrandMark(painter, canvas);
  _paintTopBarLabels(painter, canvas);
  canvas.drawRect(
    const Rect.fromLTWH(
      21.33,
      57.33,
      SharePosterPainter.logicalWidth - 42.67,
      0.33,
    ),
    Paint()..color = painter._hairline,
  );
}

void _paintBrandMark(SharePosterPainter painter, Canvas canvas) {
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
        [painter._accent, painter._accentCool],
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
}

void _paintTopBarLabels(SharePosterPainter painter, Canvas canvas) {
  final strings = painter.strings;
  final operatorName = painter.payload.callsign ?? strings.anonymousOperator;

  _drawText(
    painter,
    canvas,
    'SSB RUNNER',
    _PosterText(
        at: const Offset(53.33, 17.33),
        size: 11.33,
        color: painter._text,
        maxWidth: 140,
      )
      ..weight = FontWeight.w700
      ..letterSpacing = 0.4,
  );
  _drawText(
    painter,
    canvas,
    '${strings.operator}: $operatorName',
    _PosterText(
      at: const Offset(53.33, 33.33),
      size: 7.33,
      color: painter._secondary,
      maxWidth: 285.34,
    ),
  );
  _drawText(
    painter,
    canvas,
    formatShareUtcStamp(painter.payload.endedAtUtc),
    _PosterText(
        at: const Offset(190, 19.5),
        size: 7.33,
        color: painter._secondary,
        maxWidth: SharePosterPainter.logicalWidth - 21.33 - 190,
      )
      ..align = TextAlign.right
      ..tabular = true,
  );
}

void _paintVsStrip(
  SharePosterPainter painter,
  Canvas canvas,
  ChallengeTarget target,
  double y,
) {
  final strings = painter.strings;
  final rect = RRect.fromRectAndRadius(
    Rect.fromLTWH(21.33, y, SharePosterPainter.logicalWidth - 42.67, 21.33),
    const Radius.circular(4.67),
  );
  final delta = painter.payload.score - target.score;
  final badgeColor = delta > 0
      ? painter._success
      : delta < 0
      ? painter._secondary
      : painter._accent;
  canvas
    ..drawRRect(
      rect,
      Paint()
        ..color = painter._surface.withValues(
          alpha: painter._dark ? 0.92 : 1.0,
        ),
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
    painter,
    canvas,
    'VS $opponent · $result',
    _PosterText(
      at: Offset(29.33, y + 5.33),
      size: 8,
      color: badgeColor,
      maxWidth: SharePosterPainter.logicalWidth - 58.67,
    )..weight = FontWeight.w600,
  );
}

void _paintChips(SharePosterPainter painter, Canvas canvas, double y) {
  final payload = painter.payload;
  final strings = painter.strings;
  final definition = ContestRegistry.byIdOrNull(payload.contestId);
  final chips = <String>[
    definition?.name ?? payload.contestId,
    strings.modeLabels[payload.modeId] ?? payload.modeId,
    strings.difficultyLabels[payload.difficultyId] ?? payload.difficultyId,
    strings.accentLabels[payload.accentId] ?? payload.accentId,
  ];
  var x = 21.33;
  for (final chip in chips) {
    final width = _measureText(painter, chip, 6.67, 100) + 10;
    if (x + width > SharePosterPainter.logicalWidth - 21.33) break;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, y, width, 14),
      const Radius.circular(7),
    );
    canvas
      ..drawRRect(
        rect,
        Paint()
          ..color = painter._surface.withValues(
            alpha: painter._dark ? 0.82 : 1.0,
          ),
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
      chip,
      _PosterText(
        at: Offset(x + 5, y + 2.8),
        size: 6.67,
        color: painter._secondary,
        maxWidth: 93.33,
      ),
    );
    x += width + 4;
  }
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
