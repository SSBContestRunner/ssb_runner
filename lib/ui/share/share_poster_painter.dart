import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_formatters.dart';
import 'package:ssb_runner/ui/share/share_poster_strings.dart';

part 'share_poster_details.dart';
part 'share_poster_sections.dart';
part 'share_poster_text.dart';

/// Which poster skin to render. Independent of the app theme so the light
/// variant keeps its contrast in the dark UI (and vice versa).
enum SharePosterTheme { light, dark }

/// Everything the poster draws, independent of how it is skinned.
class SharePosterModel {
  const new({
    required this.payload,
    required this.strings,
    required this.showChallenge,
  });

  final SharePayload payload;
  final SharePosterStrings strings;
  final bool showChallenge;

  /// True when the two models would paint differently.
  bool differsFrom(SharePosterModel other) =>
      other.payload.token != payload.token ||
      other.showChallenge != showChallenge ||
      other.strings != strings;
}

/// How the poster is skinned and where its QR code points.
class SharePosterStyle {
  const new({required this.theme, this.shareBaseUrl});

  final SharePosterTheme theme;
  final String? shareBaseUrl;

  /// True when the two styles would paint differently.
  bool differsFrom(SharePosterStyle other) =>
      other.theme != theme || other.shareBaseUrl != shareBaseUrl;
}

/// Renders the 3:4 portrait poster (design §4).
///
/// The layout is authored in a 360 x 480 logical coordinate space and exported
/// at 3x (1080 x 1440) so the same numbers can be mirrored by the landing page
/// canvas renderer. Colours follow the Clear Sky palette.
class SharePosterPainter extends CustomPainter {
  new({required this.model, required this.style});

  /// Logical layout size, shared with the landing page renderer.
  static const double logicalWidth = 360;
  static const double logicalHeight = 480;

  /// Output scale: 360 x 480 logical -> 1080 x 1440 pixels.
  static const double exportScale = 3;
  static const double posterWidth = logicalWidth * exportScale;
  static const double posterHeight = logicalHeight * exportScale;

  /// Brand domain printed on the poster footer.
  static const String displayHost = 'ssbrunner.com';

  final SharePosterModel model;
  final SharePosterStyle style;

  SharePayload get payload => model.payload;
  SharePosterStrings get strings => model.strings;
  String? get shareBaseUrl => style.shareBaseUrl;

  bool get _dark => style.theme == SharePosterTheme.dark;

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

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / logicalWidth, size.height / logicalHeight);

    _paintBackground(this, canvas);
    _paintTopBar(this, canvas);

    var y = 72.0;
    final target = payload.challengeTarget;
    if (model.showChallenge && target != null) {
      _paintVsStrip(this, canvas, target, y);
      y += 29.33;
    }

    _paintChips(this, canvas, y);
    y += 22.67;

    _paintScore(this, canvas, y);
    y += 77.33;

    _paintMetricGrid(this, canvas, y);
    y += 97.33;

    _paintDetails(this, canvas, y);
    _paintFooter(this, canvas);
    canvas.restore();
  }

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
      old.model.differsFrom(model) || old.style.differsFrom(style);
}
