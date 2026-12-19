import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/nfkc_ascii_table.g.dart';

final RegExp _callsignPattern = RegExp(r'^[A-Z0-9/]{3,12}$');
final RegExp _exchangePattern = RegExp(r'^[0-9]{1,6}$');
final RegExp _leadingZeros = RegExp('^0+(?=.)');

Map<int, String>? _nfkcTable;

/// Normalizes a raw callsign per Protocol v1 §3.
///
/// Returns null when [raw] is structurally invalid: longer than 16 Unicode
/// scalars, contains a code point whose NFKC expansion is not ASCII-only,
/// contains illegal characters (never deleted), or is outside `3..12`
/// characters after normalization.
String? normalizeCallsign(String raw) {
  final normalized = _normalizeAsciiText(raw);
  if (normalized == null) {
    return null;
  }
  final upper = _asciiUpper(normalized);
  if (!_callsignPattern.hasMatch(upper)) {
    return null;
  }
  return upper;
}

/// Normalizes a raw exchange for [contestId] per Protocol v1 §3.
///
/// Protocol v1 only supports `CQ-WPX`; any other contest id fails closed.
/// Leading zeros are stripped while always keeping at least one digit.
String? normalizeExchange(String raw, String contestId) {
  if (contestId != kContestId) {
    return null;
  }
  final normalized = _normalizeAsciiText(raw);
  if (normalized == null || !_exchangePattern.hasMatch(normalized)) {
    return null;
  }
  return normalized.replaceFirst(_leadingZeros, '');
}

/// Whether [raw] normalizes to a valid callsign.
bool isValidCallsign(String raw) => normalizeCallsign(raw) != null;

/// Whether [raw] normalizes to a valid exchange for [contestId].
bool isValidExchange(String raw, [String contestId = kContestId]) =>
    normalizeExchange(raw, contestId) != null;

/// Length check, NFKC-to-ASCII expansion and ASCII whitespace trimming shared
/// by callsign and exchange normalization.
String? _normalizeAsciiText(String raw) {
  // Length is counted in Unicode scalar values on the raw client string.
  if (raw.runes.length > kRawFieldMaxChars) {
    return null;
  }
  final expanded = _expandNfkcAscii(raw);
  if (expanded == null) {
    return null;
  }
  return _trimAsciiWhitespace(expanded);
}

String? _expandNfkcAscii(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    if (rune <= 0x7F) {
      buffer.writeCharCode(rune);
      continue;
    }
    final mapped = _nfkcMap()[rune];
    if (mapped == null) {
      return null;
    }
    buffer.write(mapped);
  }
  return buffer.toString();
}

Map<int, String> _nfkcMap() => _nfkcTable ??= _parseNfkcTable();

Map<int, String> _parseNfkcTable() {
  final table = <int, String>{};
  for (final line in kNfkcAsciiTableTsv.split('\n')) {
    if (line.isEmpty) {
      continue;
    }
    final tab = line.indexOf('\t');
    final codePoint = int.parse(line.substring(0, tab), radix: 16);
    // The fixture escapes a literal backslash as a doubled backslash.
    table[codePoint] = line.substring(tab + 1).replaceAll(r'\\', r'\');
  }
  return table;
}

bool _isAsciiWhitespace(int unit) =>
    unit == 0x20 ||
    unit == 0x09 ||
    unit == 0x0A ||
    unit == 0x0D ||
    unit == 0x0C ||
    unit == 0x0B;

String _trimAsciiWhitespace(String value) {
  var start = 0;
  var end = value.length;
  while (start < end && _isAsciiWhitespace(value.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isAsciiWhitespace(value.codeUnitAt(end - 1))) {
    end--;
  }
  return value.substring(start, end);
}

String _asciiUpper(String value) {
  final upper = List<int>.of(value.codeUnits);
  var changed = false;
  for (var i = 0; i < upper.length; i++) {
    final unit = upper[i];
    if (unit >= 0x61 && unit <= 0x7A) {
      upper[i] = unit - 0x20;
      changed = true;
    }
  }
  return changed ? String.fromCharCodes(upper) : value;
}
