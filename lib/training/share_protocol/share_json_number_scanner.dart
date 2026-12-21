import 'package:ssb_runner/training/share_protocol/share_json_fatal.dart';

/// Scans one strict JSON number and reports canonical integer status.
abstract final class ShareJsonNumberScanner {
  /// Scans from [start], returning the end offset and parsed integer value.
  static ({int end, bool canonical, int? value}) scan(
    String source,
    int start,
    String path,
  ) {
    final scanner = _NumberScan(source, start, path)..scan();
    final raw = source.substring(start, scanner.pos);
    final canonical = _isCanonicalInteger(raw);
    final parsed = canonical ? int.tryParse(raw) : null;
    return (end: scanner.pos, canonical: canonical, value: parsed);
  }
}

bool _isCanonicalInteger(String raw) {
  if (raw == '-0') return false;
  return !raw.contains('.') && !raw.contains('e') && !raw.contains('E');
}

class _NumberScan {
  new(this.source, this.pos, this.path);

  final String source;
  final String path;
  int pos;

  void scan() {
    _scanLeadingSign();
    _scanIntegerPart();
    _scanFraction();
    _scanExponent();
  }

  void _scanLeadingSign() {
    if (_peek(0x2D)) pos++;
  }

  void _scanIntegerPart() {
    if (_peek(0x30)) {
      pos++;
      return;
    }
    if (pos < source.length && _isDigit(source.codeUnitAt(pos))) {
      _skipDigits();
      return;
    }
    _fail();
  }

  void _scanFraction() {
    if (!_peek(0x2E)) return;
    pos++;
    _requireDigits();
  }

  void _scanExponent() {
    if (!_peek(0x65) && !_peek(0x45)) return;
    pos++;
    if (_peek(0x2B) || _peek(0x2D)) pos++;
    _requireDigits();
  }

  void _requireDigits() {
    if (pos >= source.length || !_isDigit(source.codeUnitAt(pos))) _fail();
    _skipDigits();
  }

  void _skipDigits() {
    while (pos < source.length && _isDigit(source.codeUnitAt(pos))) {
      pos++;
    }
  }

  bool _peek(int code) => pos < source.length && source.codeUnitAt(pos) == code;

  bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

  Never _fail() {
    throw ShareJsonFatal('envelope', path.isEmpty ? '/' : path);
  }
}
