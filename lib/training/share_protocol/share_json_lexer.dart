import 'dart:convert';

import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';

/// Fatal envelope failure raised by the strict JSON lexer.
class ShareJsonFatal implements Exception {
  new(this.reason, this.path);

  /// `envelope` or `limit`.
  final String reason;

  /// Pointer path of the failure.
  final String path;
}

/// Strict JSON lexer with duplicate keys, limits and canonical numbers.
class ShareJsonLexer {
  new(this.source);

  /// UTF-8 decoded JSON text.
  final String source;

  final List<ShareJsonIssue> issues = <ShareJsonIssue>[];
  int _pos = 0;

  /// Parses the root object and returns the AST.
  ShareJsonNode parseDocument() {
    _skipWhitespace();
    final node = _parseValue(1, '');
    _skipWhitespace();
    if (_pos != source.length) {
      throw ShareJsonFatal('envelope', '/');
    }
    if (node.kind != ShareJsonKind.object) {
      throw ShareJsonFatal('envelope', '/');
    }
    return node;
  }

  ShareJsonNode _parseValue(int depth, String path) {
    if (_pos >= source.length) {
      throw ShareJsonFatal('envelope', path.isEmpty ? '/' : path);
    }
    final code = source.codeUnitAt(_pos);
    if (code == 0x7B) return _parseObject(depth, path);
    if (code == 0x5B) return _parseArray(depth, path);
    if (code == 0x22) return _parseStringNode(path);
    if (code == 0x74 || code == 0x66) return _parseBool(path);
    if (code == 0x6E) return _parseNull(path);
    if (code == 0x2D || _isDigit(code)) return _parseNumber(path);
    throw ShareJsonFatal('envelope', path.isEmpty ? '/' : path);
  }

  ShareJsonNode _parseObject(int depth, String path) {
    _checkDepth(depth, path);
    _pos++;
    final entries = <ShareJsonEntry>[];
    final seen = <String>{};
    _skipWhitespace();
    if (_peek(0x7D)) {
      _pos++;
      return ShareJsonNode.object(entries);
    }
    while (true) {
      _skipWhitespace();
      if (!_peek(0x22)) throw ShareJsonFatal('envelope', _scope(path));
      final key = _readKey(path);
      if (utf8.encode(key).length > ShareProtocolLimits.objectKeyBytes) {
        throw ShareJsonFatal('limit', _scope(path));
      }
      _skipWhitespace();
      _expect(0x3A, path);
      _skipWhitespace();
      final childPath = '$path/$key';
      final value = _parseValue(depth + 1, childPath);
      if (!seen.add(key)) issues.add(ShareJsonIssue(_scope(path), 'duplicate'));
      entries.add(ShareJsonEntry(key, value));
      _skipWhitespace();
      if (_peek(0x2C)) {
        _pos++;
        continue;
      }
      _expect(0x7D, path);
      return ShareJsonNode.object(entries);
    }
  }

  ShareJsonNode _parseArray(int depth, String path) {
    _checkDepth(depth, path);
    _pos++;
    final items = <ShareJsonNode>[];
    _skipWhitespace();
    if (_peek(0x5D)) {
      _pos++;
      return ShareJsonNode.array(items);
    }
    while (true) {
      _skipWhitespace();
      final itemPath = '$path/${items.length}';
      items.add(_parseValue(depth + 1, itemPath));
      _skipWhitespace();
      if (_peek(0x2C)) {
        _pos++;
        continue;
      }
      _expect(0x5D, path);
      return ShareJsonNode.array(items);
    }
  }

  ShareJsonNode _parseStringNode(String path) {
    final value = _readString(path);
    if (utf8.encode(value).length > ShareProtocolLimits.stringValueBytes) {
      issues.add(ShareJsonIssue(_scope(path), 'limit'));
    }
    return ShareJsonNode.string(value);
  }

  ShareJsonNode _parseBool(String path) {
    if (_consumeLiteral('true')) return ShareJsonNode.boolValue(true);
    if (_consumeLiteral('false')) return ShareJsonNode.boolValue(false);
    throw ShareJsonFatal('envelope', _scope(path));
  }

  ShareJsonNode _parseNull(String path) {
    if (_consumeLiteral('null')) return ShareJsonNode.nullValue();
    throw ShareJsonFatal('envelope', _scope(path));
  }

  ShareJsonNode _parseNumber(String path) {
    final start = _pos;
    _scanNumber(path);
    final raw = source.substring(start, _pos);
    final canonical = _isCanonicalInteger(raw);
    final parsed = canonical ? int.tryParse(raw) : null;
    if (!canonical || parsed == null) {
      issues.add(ShareJsonIssue(_scope(path), 'malformed'));
    }
    return ShareJsonNode.number(raw, parsed);
  }

  void _scanNumber(String path) {
    if (_peek(0x2D)) _pos++;
    if (_peek(0x30)) {
      _pos++;
    } else if (_pos < source.length && _isDigit(source.codeUnitAt(_pos))) {
      _skipDigits();
    } else {
      throw ShareJsonFatal('envelope', _scope(path));
    }
    if (_peek(0x2E)) {
      _pos++;
      _requireDigits(path);
    }
    if (_peek(0x65) || _peek(0x45)) {
      _pos++;
      if (_peek(0x2B) || _peek(0x2D)) _pos++;
      _requireDigits(path);
    }
  }

  void _requireDigits(String path) {
    if (_pos >= source.length || !_isDigit(source.codeUnitAt(_pos))) {
      throw ShareJsonFatal('envelope', _scope(path));
    }
    _skipDigits();
  }

  void _skipDigits() {
    while (_pos < source.length && _isDigit(source.codeUnitAt(_pos))) {
      _pos++;
    }
  }

  String _readKey(String path) {
    _pos++;
    final buffer = StringBuffer();
    while (_pos < source.length) {
      final code = source.codeUnitAt(_pos);
      if (code == 0x22) {
        _pos++;
        return buffer.toString();
      }
      if (code == 0x5C) {
        _pos++;
        _readEscape(buffer, path);
        continue;
      }
      if (code < 0x20) throw ShareJsonFatal('envelope', _scope(path));
      buffer.writeCharCode(code);
      _pos++;
    }
    throw ShareJsonFatal('envelope', _scope(path));
  }

  String _readString(String path) {
    _pos++;
    final buffer = StringBuffer();
    while (_pos < source.length) {
      final code = source.codeUnitAt(_pos);
      if (code == 0x22) {
        _pos++;
        return buffer.toString();
      }
      if (code == 0x5C) {
        _pos++;
        _readEscape(buffer, path);
        continue;
      }
      if (code < 0x20) throw ShareJsonFatal('envelope', _scope(path));
      buffer.writeCharCode(code);
      _pos++;
    }
    throw ShareJsonFatal('envelope', _scope(path));
  }

  void _readEscape(StringBuffer buffer, String path) {
    if (_pos >= source.length) throw ShareJsonFatal('envelope', _scope(path));
    final code = source.codeUnitAt(_pos++);
    const simple = <int, int>{
      0x22: 0x22,
      0x5C: 0x5C,
      0x2F: 0x2F,
      0x62: 0x08,
      0x66: 0x0C,
      0x6E: 0x0A,
      0x72: 0x0D,
      0x74: 0x09,
    };
    final mapped = simple[code];
    if (mapped != null) {
      buffer.writeCharCode(mapped);
      return;
    }
    if (code != 0x75) throw ShareJsonFatal('envelope', _scope(path));
    _readUnicodeEscape(buffer, path);
  }

  void _readUnicodeEscape(StringBuffer buffer, String path) {
    final first = _readHex4(path);
    if (first >= 0xD800 && first <= 0xDBFF) {
      if (_tryLowSurrogate(path)) {
        final low = _lastLow;
        buffer
          ..writeCharCode(first)
          ..writeCharCode(low);
        return;
      }
      issues.add(ShareJsonIssue(_scope(path), 'malformed'));
      buffer.writeCharCode(0xFFFD);
      return;
    }
    if (first >= 0xDC00 && first <= 0xDFFF) {
      issues.add(ShareJsonIssue(_scope(path), 'malformed'));
      buffer.writeCharCode(0xFFFD);
      return;
    }
    buffer.writeCharCode(first);
  }

  int _lastLow = 0;

  bool _tryLowSurrogate(String path) {
    if (_pos + 6 > source.length) return false;
    if (source.codeUnitAt(_pos) != 0x5C ||
        source.codeUnitAt(_pos + 1) != 0x75) {
      return false;
    }
    final saved = _pos;
    _pos += 2;
    final low = _readHex4(path);
    if (low >= 0xDC00 && low <= 0xDFFF) {
      _lastLow = low;
      return true;
    }
    _pos = saved;
    return false;
  }

  int _readHex4(String path) {
    if (_pos + 4 > source.length) {
      throw ShareJsonFatal('envelope', _scope(path));
    }
    var value = 0;
    for (var i = 0; i < 4; i++) {
      final digit = _hexValue(source.codeUnitAt(_pos++));
      if (digit < 0) throw ShareJsonFatal('envelope', _scope(path));
      value = (value << 4) | digit;
    }
    return value;
  }

  int _hexValue(int code) {
    if (code >= 0x30 && code <= 0x39) return code - 0x30;
    if (code >= 0x61 && code <= 0x66) return code - 0x61 + 10;
    if (code >= 0x41 && code <= 0x46) return code - 0x41 + 10;
    return -1;
  }

  bool _consumeLiteral(String literal) {
    if (!source.startsWith(literal, _pos)) return false;
    _pos += literal.length;
    return true;
  }

  bool _isCanonicalInteger(String raw) {
    if (raw == '-0') return false;
    return !raw.contains('.') && !raw.contains('e') && !raw.contains('E');
  }

  bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

  bool _peek(int code) =>
      _pos < source.length && source.codeUnitAt(_pos) == code;

  void _expect(int code, String path) {
    if (!_peek(code)) throw ShareJsonFatal('envelope', _scope(path));
    _pos++;
  }

  void _skipWhitespace() {
    while (_pos < source.length) {
      final code = source.codeUnitAt(_pos);
      if (code != 0x20 && code != 0x09 && code != 0x0A && code != 0x0D) break;
      _pos++;
    }
  }

  void _checkDepth(int depth, String path) {
    if (depth > ShareProtocolLimits.jsonContainerDepth) {
      throw ShareJsonFatal('limit', _scope(path));
    }
  }

  String _scope(String path) => path.isEmpty ? '/' : path;
}
