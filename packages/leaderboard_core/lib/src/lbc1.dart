import 'dart:convert';
import 'dart:typed_data';

/// Largest integer LBC1 encodes: `2^53 - 1` (JSON/JS safe integer range).
const int kLbc1MaxSafeInteger = 9007199254740991;

/// Smallest integer LBC1 encodes: `-(2^53 - 1)`.
const int kLbc1MinSafeInteger = -9007199254740991;

const int _tagInt = 0x01;
const int _tagString = 0x02;
const int _tagBool = 0x03;
const int _tagArray = 0x04;
const int _tagMap = 0x05;
const int _tagBytes = 0x06;

/// Encodes [value] using the canonical LBC1 binary encoding (Protocol v1 §2.1).
///
/// Supported values are `int` within `[-(2^53-1), 2^53-1]`, `String`, `bool`,
/// `List<Object?>`, `Map<String, Object?>` sorted by UTF-8 key bytes and
/// `Uint8List`. `null`, floats and any other type are rejected.
Uint8List lbc1Encode(Object? value) {
  final builder = BytesBuilder(copy: false);
  _encodeValue(builder, value);
  return builder.toBytes();
}

/// Strictly decodes [bytes] encoded with [lbc1Encode].
///
/// Rejects unknown tags, truncated payloads, trailing bytes, non-canonical map
/// key order, duplicate keys, invalid UTF-8 and integers outside the safe
/// range.
Object? lbc1Decode(Uint8List bytes) {
  final reader = _Lbc1Reader(bytes);
  final value = reader.readValue();
  if (!reader.isAtEnd) {
    throw const FormatException('LBC1 trailing bytes');
  }
  return value;
}

void _encodeValue(BytesBuilder out, Object? value) {
  if (value == null) {
    throw ArgumentError('LBC1 does not encode null');
  }
  if (value is bool) {
    out
      ..addByte(_tagBool)
      ..addByte(value ? 1 : 0);
    return;
  }
  if (value is int) {
    _encodeInt(out, value);
    return;
  }
  if (value is String) {
    out.addByte(_tagString);
    _writeUtf8String(out, value);
    return;
  }
  if (value is Uint8List) {
    out.addByte(_tagBytes);
    _writeU32(out, value.length);
    out.add(value);
    return;
  }
  if (value is List<Object?>) {
    out.addByte(_tagArray);
    _writeU32(out, value.length);
    for (final element in value) {
      _encodeValue(out, element);
    }
    return;
  }
  if (value is Map<Object?, Object?>) {
    _encodeMap(out, value);
    return;
  }
  throw ArgumentError('Unsupported LBC1 value type: ${value.runtimeType}');
}

void _encodeMap(BytesBuilder out, Map<Object?, Object?> value) {
  final keys = <_EncodedKey>[];
  for (final key in value.keys) {
    if (key is! String) {
      throw ArgumentError('LBC1 map keys must be strings, got $key');
    }
    keys.add(_EncodedKey(key, utf8.encode(key)));
  }
  keys.sort((a, b) => _compareBytes(a.bytes, b.bytes));
  out.addByte(_tagMap);
  _writeU32(out, keys.length);
  for (final key in keys) {
    out.addByte(_tagString);
    _writeU32(out, key.bytes.length);
    out.add(key.bytes);
    _encodeValue(out, value[key.value]);
  }
}

void _encodeInt(BytesBuilder out, int value) {
  if (value < kLbc1MinSafeInteger || value > kLbc1MaxSafeInteger) {
    throw ArgumentError.value(
      value,
      'value',
      'LBC1 integers must stay within the 2^53 safe range',
    );
  }
  final data = ByteData(8)..setInt64(0, value);
  out
    ..addByte(_tagInt)
    ..add(data.buffer.asUint8List());
}

void _writeU32(BytesBuilder out, int value) {
  final data = ByteData(4)..setUint32(0, value);
  out.add(data.buffer.asUint8List());
}

void _writeUtf8String(BytesBuilder out, String value) {
  final bytes = utf8.encode(value);
  _writeU32(out, bytes.length);
  out.add(bytes);
}

int _compareBytes(List<int> left, List<int> right) {
  final shortest = left.length < right.length ? left.length : right.length;
  for (var i = 0; i < shortest; i++) {
    final difference = left[i] - right[i];
    if (difference != 0) {
      return difference;
    }
  }
  return left.length - right.length;
}

class _EncodedKey {
  const new(this.value, this.bytes);

  final String value;
  final List<int> bytes;
}

class _Lbc1Reader {
  new(this._bytes);

  final Uint8List _bytes;
  int _offset = 0;

  bool get isAtEnd => _offset == _bytes.length;

  Object? readValue() {
    final tag = _readByte();
    switch (tag) {
      case _tagInt:
        return _readInt();
      case _tagString:
        return _readString();
      case _tagBool:
        return _readBool();
      case _tagArray:
        return _readArray();
      case _tagMap:
        return _readMap();
      case _tagBytes:
        return _readBytes();
      default:
        throw FormatException('Unknown LBC1 tag 0x${tag.toRadixString(16)}');
    }
  }

  int _readByte() {
    if (_offset >= _bytes.length) {
      throw const FormatException('Truncated LBC1 payload');
    }
    return _bytes[_offset++];
  }

  void _ensureAvailable(int length) {
    if (_offset + length > _bytes.length) {
      throw const FormatException('Truncated LBC1 payload');
    }
  }

  Uint8List _readRaw(int length) {
    if (length < 0 || _offset + length > _bytes.length) {
      throw const FormatException('Truncated LBC1 payload');
    }
    final raw = Uint8List.sublistView(_bytes, _offset, _offset + length);
    _offset += length;
    return raw;
  }

  int _readU32() {
    _ensureAvailable(4);
    final data = ByteData.sublistView(_bytes, _offset, _offset + 4);
    _offset += 4;
    return data.getUint32(0);
  }

  int _readInt() {
    _ensureAvailable(8);
    final data = ByteData.sublistView(_bytes, _offset, _offset + 8);
    _offset += 8;
    final value = data.getInt64(0);
    if (value < kLbc1MinSafeInteger || value > kLbc1MaxSafeInteger) {
      throw const FormatException('LBC1 integer outside the 2^53 safe range');
    }
    return value;
  }

  bool _readBool() {
    final flag = _readByte();
    if (flag > 1) {
      throw FormatException(
        'Invalid LBC1 boolean byte 0x${flag.toRadixString(16)}',
      );
    }
    return flag == 1;
  }

  String _readString() {
    final length = _readU32();
    if (length > _bytes.length - _offset) {
      throw const FormatException('Truncated LBC1 string');
    }
    final raw = _readRaw(length);
    try {
      return utf8.decode(raw);
    } on FormatException {
      throw const FormatException('Invalid UTF-8 in LBC1 string');
    }
  }

  List<Object?> _readArray() {
    final count = _readU32();
    if (count > _bytes.length - _offset) {
      throw const FormatException('Truncated LBC1 array');
    }
    final result = <Object?>[];
    for (var i = 0; i < count; i++) {
      result.add(readValue());
    }
    return result;
  }

  Map<String, Object?> _readMap() {
    final count = _readU32();
    if (count > _bytes.length - _offset) {
      throw const FormatException('Truncated LBC1 map');
    }
    final result = <String, Object?>{};
    List<int>? previousKeyBytes;
    for (var i = 0; i < count; i++) {
      if (_readByte() != _tagString) {
        throw const FormatException('LBC1 map key is not a string');
      }
      final length = _readU32();
      if (length > _bytes.length - _offset) {
        throw const FormatException('Truncated LBC1 map key');
      }
      final keyBytes = _readRaw(length);
      if (previousKeyBytes != null &&
          _compareBytes(previousKeyBytes, keyBytes) >= 0) {
        throw const FormatException(
          'LBC1 map keys must be unique and sorted by UTF-8 bytes',
        );
      }
      final String key;
      try {
        key = utf8.decode(keyBytes);
      } on FormatException {
        throw const FormatException('Invalid UTF-8 in LBC1 map key');
      }
      previousKeyBytes = keyBytes;
      result[key] = readValue();
    }
    return result;
  }

  Uint8List _readBytes() {
    final length = _readU32();
    return Uint8List.fromList(_readRaw(length));
  }
}
