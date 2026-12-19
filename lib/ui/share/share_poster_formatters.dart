import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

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

/// `yyyy-MM-dd HH:mmZ` stamp printed in the poster header.
String formatShareUtcStamp(DateTime value) {
  final utc = value.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)}Z';
}

/// Draws a high-contrast QR code with a 4-module white quiet zone.
void paintQrCode(
  Canvas canvas, {
  required String data,
  required Rect rect,
  double cornerRadius = 5.33,
}) {
  final code = QrCode(
    payload: QrPayload.fromString(data),
    errorCorrectLevel: QrErrorCorrectLevel.low,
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
