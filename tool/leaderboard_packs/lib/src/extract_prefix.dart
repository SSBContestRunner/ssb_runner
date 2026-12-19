/// Mirrors `lib/common/extract_prefix.dart` without importing Flutter app code.
final RegExp _prefixRegex = RegExp('(([0-9][A-Z])|([A-Z]{1,2}))[0-9]+');

String extractPrefix(String callsign) =>
    _prefixRegex.stringMatch(callsign) ?? '';
