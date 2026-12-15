part of 'share_poster_painter.dart';

/// One poster text run in the logical coordinate space.
///
/// The four constructor arguments are the geometry every call site sets; the
/// remaining knobs default to the poster's body copy and are tuned with a
/// cascade only where the design differs.
class _PosterText {
  new({
    required this.at,
    required this.size,
    required this.color,
    required this.maxWidth,
  });

  final Offset at;
  final double size;
  final Color color;
  final double maxWidth;

  FontWeight weight = FontWeight.w400;
  double? letterSpacing;
  TextAlign align = TextAlign.left;
  bool tabular = false;
  int maxLines = 1;
}

/// Draws [text] with [run] anchored at `run.at`.
void _drawText(
  SharePosterPainter painter,
  Canvas canvas,
  String text,
  _PosterText run,
) {
  _textPainter(painter, text, run)
    ..layout(
      minWidth: run.align == TextAlign.left ? 0 : run.maxWidth,
      maxWidth: run.maxWidth,
    )
    ..paint(canvas, run.at);
}

/// Intrinsic width of [text] at the poster's body weight, clipped to
/// [maxWidth].
double _measureText(
  SharePosterPainter painter,
  String text,
  double size,
  double maxWidth,
) {
  final run = _PosterText(
    at: Offset.zero,
    size: size,
    color: painter._secondary,
    maxWidth: maxWidth,
  );
  return (_textPainter(painter, text, run)..layout(maxWidth: maxWidth)).width;
}

TextPainter _textPainter(
  SharePosterPainter painter,
  String text,
  _PosterText run,
) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(
      fontSize: run.size,
      fontWeight: run.weight,
      color: run.color,
      letterSpacing: run.letterSpacing,
      fontFamily: qsoFontFamily,
      fontFamilyFallback: painter.strings.needsCjk
          ? [painter.strings.cjkFamily]
          : null,
      fontFeatures: run.tabular
          ? const [ui.FontFeature.tabularFigures()]
          : null,
      height: 1.25,
    ),
  ),
  textDirection: TextDirection.ltr,
  textAlign: run.align,
  maxLines: run.maxLines,
  ellipsis: '…',
);
