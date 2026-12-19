/// Minimal strict JSON decoder that rejects duplicate object keys and trailing
/// data, which `dart:convert`'s `jsonDecode` silently accepts.
Object? jsonDecodeStrict(String source) {
  final parser = _StrictJsonParser(source);
  final value = parser.parseValue();
  parser.skipWhitespace();
  if (!parser.isAtEnd) {
    throw const FormatException('Trailing characters after JSON value');
  }
  return value;
}

class _StrictJsonParser {
  new(this._source);

  final String _source;
  int _offset = 0;

  bool get isAtEnd => _offset >= _source.length;

  void skipWhitespace() {
    while (!isAtEnd) {
      final unit = _source.codeUnitAt(_offset);
      if (unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D) {
        _offset++;
      } else {
        break;
      }
    }
  }

  Object? parseValue() {
    skipWhitespace();
    if (isAtEnd) {
      throw const FormatException('Unexpected end of JSON input');
    }
    final unit = _source.codeUnitAt(_offset);
    switch (unit) {
      case 0x7B: // {
        return _parseObject();
      case 0x5B: // [
        return _parseArray();
      case 0x22: // "
        return _parseString();
      case 0x74: // t
        _expectLiteral('true');
        return true;
      case 0x66: // f
        _expectLiteral('false');
        return false;
      case 0x6E: // n
        _expectLiteral('null');
        return null;
      default:
        return _parseNumber();
    }
  }

  Map<String, Object?> _parseObject() {
    _offset++;
    final result = <String, Object?>{};
    skipWhitespace();
    if (_peekCodeUnit() == 0x7D) {
      _offset++;
      return result;
    }
    while (true) {
      skipWhitespace();
      if (_peekCodeUnit() != 0x22) {
        throw FormatException('Expected JSON object key at $_offset');
      }
      final key = _parseString();
      if (result.containsKey(key)) {
        throw FormatException('Duplicate JSON object key: $key');
      }
      skipWhitespace();
      if (_peekCodeUnit() != 0x3A) {
        throw FormatException('Expected ":" after JSON key at $_offset');
      }
      _offset++;
      result[key] = parseValue();
      skipWhitespace();
      final next = _peekCodeUnit();
      if (next == 0x2C) {
        _offset++;
        continue;
      }
      if (next == 0x7D) {
        _offset++;
        return result;
      }
      throw FormatException('Expected "," or "}" at $_offset');
    }
  }

  List<Object?> _parseArray() {
    _offset++;
    final result = <Object?>[];
    skipWhitespace();
    if (_peekCodeUnit() == 0x5D) {
      _offset++;
      return result;
    }
    while (true) {
      result.add(parseValue());
      skipWhitespace();
      final next = _peekCodeUnit();
      if (next == 0x2C) {
        _offset++;
        continue;
      }
      if (next == 0x5D) {
        _offset++;
        return result;
      }
      throw FormatException('Expected "," or "]" at $_offset');
    }
  }

  String _parseString() {
    _offset++;
    final units = <int>[];
    while (!isAtEnd) {
      final unit = _source.codeUnitAt(_offset++);
      if (unit == 0x22) {
        return String.fromCharCodes(units);
      }
      if (unit < 0x20) {
        throw FormatException(
          'Unescaped control character in JSON at $_offset',
        );
      }
      if (unit != 0x5C) {
        units.add(unit);
        continue;
      }
      if (isAtEnd) {
        throw const FormatException('Truncated JSON escape');
      }
      final escape = _source.codeUnitAt(_offset++);
      switch (escape) {
        case 0x22:
          units.add(0x22);
        case 0x5C:
          units.add(0x5C);
        case 0x2F:
          units.add(0x2F);
        case 0x62:
          units.add(0x08);
        case 0x66:
          units.add(0x0C);
        case 0x6E:
          units.add(0x0A);
        case 0x72:
          units.add(0x0D);
        case 0x74:
          units.add(0x09);
        case 0x75:
          units.add(_parseUnicodeEscape());
        default:
          throw FormatException('Invalid JSON escape at $_offset');
      }
    }
    throw const FormatException('Unterminated JSON string');
  }

  int _parseUnicodeEscape() {
    if (_offset + 4 > _source.length) {
      throw const FormatException('Truncated JSON unicode escape');
    }
    final hex = _source.substring(_offset, _offset + 4);
    final value = int.tryParse(hex, radix: 16);
    if (value == null) {
      throw FormatException('Invalid JSON unicode escape: $hex');
    }
    _offset += 4;
    return value;
  }

  Object _parseNumber() {
    final start = _offset;
    if (_peekCodeUnit() == 0x2D) {
      _offset++;
    }
    if (isAtEnd) {
      throw const FormatException('Truncated JSON number');
    }
    if (_peekCodeUnit() == 0x30) {
      _offset++;
    } else if (_isDigit(_peekCodeUnit())) {
      while (_isDigit(_peekCodeUnit())) {
        _offset++;
      }
    } else {
      throw FormatException('Unexpected JSON token at $_offset');
    }
    var isInteger = true;
    if (_peekCodeUnit() == 0x2E) {
      isInteger = false;
      _offset++;
      if (!_isDigit(_peekCodeUnit())) {
        throw FormatException('Invalid JSON fraction at $_offset');
      }
      while (_isDigit(_peekCodeUnit())) {
        _offset++;
      }
    }
    final exponent = _peekCodeUnit();
    if (exponent == 0x65 || exponent == 0x45) {
      isInteger = false;
      _offset++;
      final sign = _peekCodeUnit();
      if (sign == 0x2B || sign == 0x2D) {
        _offset++;
      }
      if (!_isDigit(_peekCodeUnit())) {
        throw FormatException('Invalid JSON exponent at $_offset');
      }
      while (_isDigit(_peekCodeUnit())) {
        _offset++;
      }
    }
    final text = _source.substring(start, _offset);
    if (isInteger) {
      final value = int.tryParse(text);
      if (value == null) {
        throw FormatException('JSON integer out of range: $text');
      }
      return value;
    }
    final value = double.tryParse(text);
    if (value == null || value.isNaN || value.isInfinite) {
      throw FormatException('Invalid JSON number: $text');
    }
    return value;
  }

  int _peekCodeUnit() => isAtEnd ? -1 : _source.codeUnitAt(_offset);

  bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

  void _expectLiteral(String literal) {
    if (!_source.startsWith(literal, _offset)) {
      throw FormatException('Expected JSON literal $literal at $_offset');
    }
    _offset += literal.length;
  }
}
