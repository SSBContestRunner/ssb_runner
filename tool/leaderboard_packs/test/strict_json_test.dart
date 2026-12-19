import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

void main() {
  group('strict JSON decoder', () {
    test('decodes every JSON value type', () {
      final value = jsonDecodeStrict(r'''
{"a":1,"b":-2,"c":1.5,"d":1e2,"e":true,"f":false,"g":null,
"h":[1,"two",{"nested":"\u0041\n\t\"\\\/"}],"i":{}}
''');
      final map = value! as Map<String, Object?>;
      expect(map['a'], 1);
      expect(map['b'], -2);
      expect(map['c'], 1.5);
      expect(map['d'], 100.0);
      expect(map['e'], isTrue);
      expect(map['f'], isFalse);
      expect(map['g'], isNull);
      expect(map['h'], <Object?>[
        1,
        'two',
        <String, Object?>{'nested': 'A\n\t"\\/'},
      ]);
      expect(map['i'], <String, Object?>{});
      expect(jsonDecodeStrict('[]'), <Object?>[]);
      expect(jsonDecodeStrict('""'), '');
    });

    test('rejects duplicate object keys at any depth', () {
      expect(() => jsonDecodeStrict('{"a":1,"a":2}'), throwsFormatException);
      expect(
        () => jsonDecodeStrict('{"x":{"a":1,"a":2}}'),
        throwsFormatException,
      );
      expect(
        () => jsonDecodeStrict('[{"a":1,"b":2},{"c":3}]'),
        returnsNormally,
      );
    });

    test('rejects malformed or trailing input', () {
      for (final source in <String>[
        '',
        '{',
        '{"a"}',
        '{"a":}',
        '{"a":1,}',
        '[1,2,]',
        '{"a":1} trailing',
        '"unterminated',
        'nul',
        'tru',
        r'"bad \x escape"',
        r'"\u12"',
        '01',
        '-',
        '1.',
        '1e',
        '{"a":1]',
      ]) {
        expect(
          () => jsonDecodeStrict(source),
          throwsFormatException,
          reason: source,
        );
      }
      expect(
        () => jsonDecodeStrict('{"a":${String.fromCharCode(1)}}'),
        throwsFormatException,
      );
    });
  });
}
