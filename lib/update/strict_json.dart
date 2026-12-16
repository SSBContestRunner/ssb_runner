import 'dart:convert';

final RegExp _numberPattern = RegExp(
  r'^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?$',
);

const Set<int> _numberPunctuation = {0x2D, 0x2B, 0x2E, 0x65, 0x45};

/// Parses [bytes] as strict UTF-8 JSON.
///
/// Rejects duplicate object keys, trailing data, unescaped control characters
/// and nesting deeper than 64 levels. `dart:convert`'s decoder keeps only the
/// last duplicate key, so the manifest must never go through it.
Object? parseStrictJsonBytes(List<int> bytes) {
  final source = utf8.decode(bytes);
  return _StrictJsonParser(source).parseDocument();
}

class _StrictJsonParser {
  new(this.source);

  final String source;
  int _index = 0;
  int _depth = 0;

  Object? parseDocument() {
    final value = _parseValue();
    _skipWhitespace();
    if (_index != source.length) {
      throw const FormatException('unexpected trailing data');
    }
    return value;
  }

  Object? _parseValue() {
    _skipWhitespace();
    if (_index >= source.length) {
      throw const FormatException('unexpected end of JSON');
    }
    return switch (source.codeUnitAt(_index)) {
      0x7B => _parseObject(),
      0x5B => _parseArray(),
      0x22 => _parseString(),
      0x74 => _parseLiteral('true', true),
      0x66 => _parseLiteral('false', false),
      0x6E => _parseLiteral('null', null),
      _ => _parseNumber(),
    };
  }

  Map<String, Object?> _parseObject() {
    _enterContainer();
    _index++;
    final result = <String, Object?>{};
    _skipWhitespace();
    if (!_consume(0x7D)) {
      _parseMembers(result);
    }
    _depth--;
    return result;
  }

  void _parseMembers(Map<String, Object?> result) {
    while (true) {
      _parsePair(result);
      _skipWhitespace();
      if (_consume(0x7D)) {
        return;
      }
      if (!_consume(0x2C)) {
        throw const FormatException('expected comma or closing brace');
      }
    }
  }

  void _parsePair(Map<String, Object?> result) {
    _skipWhitespace();
    if (_index >= source.length || source.codeUnitAt(_index) != 0x22) {
      throw const FormatException('expected object key');
    }
    final key = _parseString();
    if (result.containsKey(key)) {
      throw const FormatException('duplicate object key');
    }
    _skipWhitespace();
    if (!_consume(0x3A)) {
      throw const FormatException('expected colon');
    }
    result[key] = _parseValue();
  }

  List<Object?> _parseArray() {
    _enterContainer();
    _index++;
    final result = <Object?>[];
    _skipWhitespace();
    if (!_consume(0x5D)) {
      _parseElements(result);
    }
    _depth--;
    return result;
  }

  void _parseElements(List<Object?> result) {
    while (true) {
      result.add(_parseValue());
      _skipWhitespace();
      if (_consume(0x5D)) {
        return;
      }
      if (!_consume(0x2C)) {
        throw const FormatException('expected comma or closing bracket');
      }
    }
  }

  String _parseString() {
    final start = _index;
    _index++;
    while (_index < source.length) {
      final code = source.codeUnitAt(_index);
      if (code == 0x22) {
        return _finishString(start);
      }
      _advanceStringChar(code);
    }
    throw const FormatException('unterminated string');
  }

  void _advanceStringChar(int code) {
    if (code == 0x5C) {
      _index += 2;
      if (_index > source.length) {
        throw const FormatException('unterminated escape');
      }
      return;
    }
    if (code < 0x20) {
      throw const FormatException('unescaped control character');
    }
    _index++;
  }

  String _finishString(int start) {
    _index++;
    final Object? decoded = jsonDecode(source.substring(start, _index));
    if (decoded is! String) {
      throw const FormatException('expected string');
    }
    return decoded;
  }

  Object _parseNumber() {
    final start = _index;
    while (_index < source.length && _isNumberChar(source.codeUnitAt(_index))) {
      _index++;
    }
    final token = source.substring(start, _index);
    if (!_numberPattern.hasMatch(token)) {
      throw const FormatException('invalid number');
    }
    final Object? decoded = jsonDecode(token);
    if (decoded is! num) {
      throw const FormatException('invalid number');
    }
    return decoded;
  }

  bool _isNumberChar(int code) {
    if (code >= 0x30 && code <= 0x39) {
      return true;
    }
    return _numberPunctuation.contains(code);
  }

  Object? _parseLiteral(String literal, Object? value) {
    if (!source.startsWith(literal, _index)) {
      throw const FormatException('invalid literal');
    }
    _index += literal.length;
    return value;
  }

  void _skipWhitespace() {
    while (_index < source.length) {
      final code = source.codeUnitAt(_index);
      if (code != 0x20 && code != 0x09 && code != 0x0A && code != 0x0D) {
        return;
      }
      _index++;
    }
  }

  bool _consume(int code) {
    if (_index < source.length && source.codeUnitAt(_index) == code) {
      _index++;
      return true;
    }
    return false;
  }

  void _enterContainer() {
    _depth++;
    if (_depth > 64) {
      throw const FormatException('JSON nesting too deep');
    }
  }
}
