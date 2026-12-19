import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

void main() {
  group('LBC1', () {
    test('round-trips every supported type', () {
      final value = <String, Object?>{
        'int': -42,
        'big': 9007199254740991,
        'small': -9007199254740991,
        'string': 'héllo',
        'bool': true,
        'array': <Object?>[1, 'two', false],
        'bytes': Uint8List.fromList(<int>[1, 2, 3]),
        'nested': <String, Object?>{'b': 2, 'a': 1},
      };
      final encoded = lbc1Encode(value);
      final decoded = lbc1Decode(encoded);
      expect(decoded, value);
    });

    test('sorts map keys by UTF-8 bytes', () {
      final encoded = lbc1Encode(<String, Object?>{'b': 1, 'a': 2});
      // 0x05 map, 2 keys, string "a" + int 2, string "b" + int 1.
      expect(encoded[0], 0x05);
      expect(encoded[5], 0x02);
      expect(encoded[10], 0x61);
    });

    test('rejects null, doubles and unsupported types', () {
      expect(() => lbc1Encode(null), throwsArgumentError);
      expect(() => lbc1Encode(1.5), throwsArgumentError);
      expect(() => lbc1Encode(Object()), throwsArgumentError);
      expect(() => lbc1Encode(<Object?, Object?>{1: 'x'}), throwsArgumentError);
      expect(() => lbc1Encode(9007199254740992), throwsArgumentError);
      expect(() => lbc1Encode(-9007199254740992), throwsArgumentError);
    });

    test('decoder rejects trailing bytes, truncation and bad tags', () {
      final valid = lbc1Encode(<String, Object?>{'a': 1});
      expect(
        () => lbc1Decode(Uint8List.fromList(<int>[...valid, 0])),
        throwsFormatException,
      );
      expect(
        () => lbc1Decode(Uint8List.sublistView(valid, 0, valid.length - 1)),
        throwsFormatException,
      );
      expect(
        () => lbc1Decode(Uint8List.fromList(<int>[0x7F])),
        throwsFormatException,
      );
      expect(
        () => lbc1Decode(Uint8List.fromList(<int>[0x03, 0x02])),
        throwsFormatException,
      );
      expect(
        () => lbc1Decode(Uint8List.fromList(<int>[0x02, 0, 0, 0, 1, 0xFF])),
        throwsFormatException,
      );
    });

    test('decoder rejects unsorted and duplicate map keys', () {
      // Map with one key "b" followed by "a" is not canonical.
      final unsorted = Uint8List.fromList(<int>[
        0x05, 0, 0, 0, 2, // map, 2 entries
        0x02, 0, 0, 0, 1, 0x62, 0x01, 0, 0, 0, 0, 0, 0, 0, 1, // "b": 1
        0x02, 0, 0, 0, 1, 0x61, 0x01, 0, 0, 0, 0, 0, 0, 0, 2, // "a": 2
      ]);
      expect(() => lbc1Decode(unsorted), throwsFormatException);
      final duplicate = Uint8List.fromList(<int>[
        0x05, 0, 0, 0, 2, // map, 2 entries
        0x02, 0, 0, 0, 1, 0x61, 0x01, 0, 0, 0, 0, 0, 0, 0, 1, // "a": 1
        0x02, 0, 0, 0, 1, 0x61, 0x01, 0, 0, 0, 0, 0, 0, 0, 2, // "a": 2
      ]);
      expect(() => lbc1Decode(duplicate), throwsFormatException);
    });

    test('decoder rejects integers outside the 2^53 safe range', () {
      final tooBig = Uint8List.fromList(<int>[
        0x01,
        0x7F,
        0xFF,
        0xFF,
        0xFF,
        0xFF,
        0xFF,
        0xFF,
        0xFF,
      ]);
      expect(() => lbc1Decode(tooBig), throwsFormatException);
    });
  });
}
