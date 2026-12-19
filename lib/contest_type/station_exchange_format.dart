import 'package:ssb_runner/contest_type/station_exchange.dart';

/// Strips leading zeros and pads to [digits] (digits <= 0 keeps the value).
String formatExchangeNumber(String value, int digits) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return trimmed;
  final stripped = trimmed.replaceFirst(RegExp('^0+(?=.)'), '');
  if (digits <= 0 || stripped.length >= digits) return stripped;
  return stripped.padLeft(digits, '0');
}

/// The exchange the operator transmits for the 1-based [qsoNumber], after the
/// RST and already normalised to the spoken form (leading zeros included).
///
/// Shared by [StationExchangeBuilder] and the console's read-only preview so
/// the displayed value and the transmitted value can never drift apart.
String buildMyExchangeText({
  required MyExchangePlan plan,
  required StationExchangeContext context,
  required int qsoNumber,
}) {
  if (plan.sendsSerial) {
    return formatExchangeNumber(qsoNumber.toString(), plan.serialDigits);
  }
  final parts = <String>[];
  for (final field in plan.fields) {
    final value = context.valueOf(field);
    if (value == null || value.isEmpty) continue;
    parts.add(
      field.numeric ? formatExchangeNumber(value, field.audioDigits) : value,
    );
  }
  return parts.join(' ');
}

/// Builds the operator's own exchange and normalises the received exchange for
/// over-the-air playback (per-contest leading-zero policy).
class StationExchangeBuilder {
  const new({
    required this.plan,
    required this.context,
    required this.exchangeAudioDigits,
  });

  final MyExchangePlan plan;
  final StationExchangeContext context;

  /// Digits used when reading the *received* exchange over the air.
  final int exchangeAudioDigits;

  /// The exchange the operator transmits for the 1-based [qsoNumber].
  String buildMyExchange(int qsoNumber) =>
      buildMyExchangeText(plan: plan, context: context, qsoNumber: qsoNumber);

  /// Received exchange -> spoken form. Letters pass through untouched.
  String formatExchangeForAudio(String exchange) =>
      formatExchangeForAudioDigits(exchange, exchangeAudioDigits);
}

/// Received exchange -> spoken form using the contest's audio digit width.
String formatExchangeForAudioDigits(String exchange, int audioDigits) {
  final trimmed = exchange.trim();
  if (trimmed.isEmpty) return trimmed;
  final isNumeric = trimmed.codeUnits.every(
    (unit) => unit >= 0x30 && unit <= 0x39,
  );
  if (!isNumeric) return trimmed;
  return formatExchangeNumber(trimmed, audioDigits);
}
