import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_json_number_scanner.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_codec.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_fields.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_input.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_legacy.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

String _tokenForRawJson(String rawJson) {
  final compressed = ZLibEncoder(raw: true).convert(utf8.encode(rawJson));
  return base64Url.encode(compressed).replaceAll('=', '');
}

ShareProtocolResult _readRawJson(String rawJson, {String? marker}) {
  return ShareProtocolReader.readToken(
    _tokenForRawJson(rawJson),
    markerVersion: marker,
  );
}

void main() {
  group('strict JSON lexer edge paths', () {
    void fatal(String source, String reason, String path) {
      expect(
        () => ShareJsonLexer(source).parseDocument(),
        throwsA(
          isA<ShareJsonFatal>()
              .having((error) => error.reason, 'reason', reason)
              .having((error) => error.path, 'path', path),
        ),
      );
    }

    test('rejects malformed documents and escapes', () {
      fatal('{}x', 'envelope', '/');
      fatal('[]', 'envelope', '/');
      fatal('{"a":', 'envelope', '/a');
      fatal('{"a":@}', 'envelope', '/a');
      fatal('{"a":tru}', 'envelope', '/a');
      fatal('{"a":nul}', 'envelope', '/a');
      fatal('{"abc', 'envelope', '/');
      fatal('{"a":"abc', 'envelope', '/a');
      fatal(r'{"a":"\u', 'envelope', '/a');
      expect(
        () => ShareJsonLexer(r'{"a":"\u00G1"}').parseDocument(),
        throwsA(isA<ShareJsonFatal>()),
      );
    });

    test('parses empty arrays, literals, numbers and unicode escapes', () {
      final empty = ShareJsonLexer('{"a":[]}').parseDocument();
      expect(empty.field('a')!.items, isEmpty);
      final nullNode = ShareJsonLexer('{"a":null}').parseDocument();
      expect(nullNode.field('a')!.kind, ShareJsonKind.nullValue);
      final node = ShareJsonLexer(
        r'{"pair":"\uD83D\uDE00","single":"\u0041","low":"\uDE00",'
        r'"badPair":"\uD83D\u0041","upper":"\uABCD",'
        '"flag":false,"nothing":null,"num":1.5}',
      ).parseDocument();
      expect(node.field('pair')!.stringValue, '\u{1F600}');
      expect(node.field('single')!.stringValue, 'A');
      expect(node.field('low')!.stringValue, String.fromCharCode(0xFFFD));
      expect(
        node.field('badPair')!.stringValue,
        '${String.fromCharCode(0xFFFD)}A',
      );
      expect(node.field('upper')!.stringValue, String.fromCharCode(0xABCD));
      expect(node.field('flag')!.boolValue, isFalse);
      expect(node.field('nothing')!.kind, ShareJsonKind.nullValue);
      expect(node.field('num')!.rawNumber, '1.5');
      expect(node.keys, <String>[
        'pair',
        'single',
        'low',
        'badPair',
        'upper',
        'flag',
        'nothing',
        'num',
      ]);
    });
  });

  group('number scanner edge paths', () {
    test('reports non-canonical fractions and malformed numbers', () {
      final fraction = ShareJsonNumberScanner.scan('1.5', 0, '/d');
      expect(fraction.end, 3);
      expect(fraction.canonical, isFalse);
      expect(fraction.value, isNull);
      expect(
        () => ShareJsonNumberScanner.scan('-x', 0, ''),
        throwsA(
          isA<ShareJsonFatal>()
              .having((error) => error.reason, 'reason', 'envelope')
              .having((error) => error.path, 'path', '/'),
        ),
      );
      expect(
        () => ShareJsonNumberScanner.scan('1.', 0, '/e/0/d/x'),
        throwsA(
          isA<ShareJsonFatal>().having(
            (error) => error.path,
            'path',
            '/e/0/d/x',
          ),
        ),
      );
    });
  });

  group('codec edge paths', () {
    test('rejects invalid tokens and decodes stored blocks', () {
      expect(
        ShareProtocolEnvelopeException('limit', '/x').toString(),
        'ShareProtocolEnvelopeException(limit, /x)',
      );
      void reject(String token, String reason) {
        expect(
          () => ShareProtocolCodec.decodeToken(token),
          throwsA(
            isA<ShareProtocolEnvelopeException>().having(
              (error) => error.reason,
              'reason',
              reason,
            ),
          ),
        );
      }

      reject('A' * 1025, 'limit');
      reject('', 'envelope');
      reject(r'abc$', 'envelope');
      reject('abcde', 'envelope');
      reject('AB', 'envelope');
      final bomBytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('{}')];
      final bomToken = base64Url
          .encode(ZLibEncoder(raw: true).convert(bomBytes))
          .replaceAll('=', '');
      reject(bomToken, 'envelope');
      final invalidUtf8 = <int>[0x7B, 0xFF, 0x7D];
      final invalidUtf8Token = base64Url
          .encode(ZLibEncoder(raw: true).convert(invalidUtf8))
          .replaceAll('=', '');
      reject(invalidUtf8Token, 'envelope');
      final oversized = List<int>.filled(2049, 0x61);
      final oversizedToken = base64Url
          .encode(ZLibEncoder(raw: true).convert(oversized))
          .replaceAll('=', '');
      reject(oversizedToken, 'limit');

      final data = utf8.encode('{"v":1}');
      final length = data.length;
      final storedRaw = <int>[
        0x01,
        length & 0xff,
        (length >> 8) & 0xff,
        (~length) & 0xff,
        ((~length) >> 8) & 0xff,
        ...data,
      ];
      final storedToken = base64Url.encode(storedRaw).replaceAll('=', '');
      final envelope = ShareProtocolCodec.decodeToken(storedToken);
      expect(envelope.rawJson, '{"v":1}');
      expect(envelope.bytes, data.length);
    });
  });

  group('protocol reader edge paths', () {
    test('handles token limits and marker failures', () {
      final tooLong = ShareProtocolReader.readToken('a' * 1025);
      expect(tooLong.format, 'unreadable');
      expect(tooLong.diagnostics.first.reason, 'limit');
      final badV = _readRawJson('{"v":1.5,"e":[]}');
      expect(badV.diagnostics.first.reason, 'envelope');
      final both = _readRawJson('{"v":1,"e":[]}');
      expect(both.diagnostics.first.reason, 'marker');
      final missing = _readRawJson('{"gv":1,"pf":"practice"}');
      expect(missing.diagnostics.first.reason, 'envelope');
    });

    test('validates root duplicates, e array, prerequisites and scopes', () {
      final duplicate = _readRawJson('{"e":[],"e":[]}');
      expect(duplicate.format, 'unreadable');
      expect(duplicate.diagnostics.first.reason, 'envelope');
      final badE = _readRawJson('{"e":1}');
      expect(badE.format, 'unreadable');
      expect(badE.diagnostics.first.reason, 'envelope');

      final prereqRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 's',
            'd': <String, Object?>{
              'c': 'CQ-WPX',
              'm': 'run',
              'a': 'auto',
              'ph': 'standard',
              'dm': 60,
            },
          },
        ],
      });
      final prereq = _readRawJson(prereqRaw);
      expect(prereq.format, 'new');
      expect(
        prereq.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'missing' && diagnostic.element == 'd',
        ),
        isTrue,
      );

      final scopeRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 's',
            'd': <String, Object?>{
              'c': 'ARRL-DX',
              'm': 'run',
              'a': 'auto',
              'ph': 'standard',
              'dm': 60,
            },
          },
          <String, Object?>{
            't': 'c',
            'd': <String, Object?>{
              'qs': 12,
              'as': 10,
              'gv': 2,
              'pf': 'practice',
              'pool': 'pool1',
              'audio': 'a1',
              'rules': 'r1',
            },
          },
        ],
      });
      final scoped = _readRawJson(scopeRaw);
      expect(scoped.format, 'new');
      expect(
        scoped.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'conflict' && diagnostic.field == 'c',
        ),
        isTrue,
      );
    });

    test('validates scalar field kinds and element structure', () {
      final scalarRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'o',
            'd': <String, Object?>{'cs': 1},
          },
          <String, Object?>{
            't': 'd',
            'd': <String, Object?>{'id': 'custom', 'hiss': 'yes'},
          },
          <String, Object?>{
            't': 's',
            'd': <String, Object?>{'dm': 'x'},
          },
        ],
      });
      final scalar = _readRawJson(scalarRaw);
      expect(
        scalar.diagnostics
            .where((diagnostic) => diagnostic.reason == 'malformed')
            .length,
        greaterThanOrEqualTo(3),
      );

      final structuralRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          1,
          <String, Object?>{'t': 'BAD'},
          <String, Object?>{
            't': 'o',
            'd': <String, Object?>{'cs': 'ABC'},
            'zz': 1,
          },
          <String, Object?>{'t': 'o'},
          <String, Object?>{'t': 'o', 'd': 1},
          <String, Object?>{
            't': 'd',
            'd': <String, Object?>{'id': 'standard', 'm': 'run'},
            'e': <Object?>[],
          },
          <String, Object?>{
            't': 'o',
            'd': <String, Object?>{'cs': 'ABC'},
            'e': <Object?>[],
          },
          <String, Object?>{
            't': 'o',
            'd': <String, Object?>{'cs': 'ABC'},
            'e': <Object?>[
              <String, Object?>{'t': 'x'},
            ],
          },
        ],
      });
      final structural = _readRawJson(structuralRaw);
      expect(structural.format, 'new');
      expect(
        structural.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'unknown_value' && diagnostic.key == 'zz',
        ),
        isTrue,
      );
      expect(
        structural.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'malformed' && diagnostic.field == 'e',
        ),
        isTrue,
      );
      expect(
        structural.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'unknown_value' && diagnostic.key == 'e',
        ),
        isTrue,
      );
    });

    test('enforces element depth and field reader edges', () {
      final env = ShareProtocolEnvironment.firstPhaseReader();
      final direct = ShareFieldReader.read(
        ShareReadContext(env),
        ShareProtocolElement('o', '/e/0', <String, Object?>{}),
        ShareJsonNode.string('x'),
      );
      expect(direct, isEmpty);

      ShareProtocolSchema.types['zz'] = ShareProtocolTypeSpec('zz')
        ..fields = <String>['arr']
        ..allowedChildTypes = <String>['zz'];
      ShareProtocolSchema.fields['zz.arr'] = ShareProtocolFieldSpec('zz', 'arr')
        ..type = 'array'
        ..affectedOperations = <String>['view'];
      try {
        final data = ShareJsonLexer('{"arr":"x"}').parseDocument();
        final out = ShareFieldReader.read(
          ShareReadContext(ShareProtocolEnvironment.firstPhaseReader()),
          ShareProtocolElement('zz', '/e/0', <String, Object?>{}),
          data,
        );
        expect(out, isEmpty);
        const depthRaw =
            '{"e":[{"t":"zz","d":{},"e":[{"t":"zz","d":{},"e":['
            '{"t":"zz","d":{},"e":[{"t":"zz","d":{},"e":['
            '{"t":"zz","d":{}}]}]}]}]}]}';
        final depth = _readRawJson(depthRaw);
        expect(depth.format, 'unreadable');
        expect(depth.diagnostics.first.reason, 'limit');
      } finally {
        ShareProtocolSchema.types.remove('zz');
        ShareProtocolSchema.fields.remove('zz.arr');
      }
    });
  });

  group('difficulty and effect edge paths', () {
    test('covers difficulty identity, behaviour and format branches', () {
      final cases = <String>[
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'weird'},
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'standard', 'm': 'warp'},
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'standard', 'm': 'run', 'pv': 2},
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'custom', 'src': 'weird'},
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{
                'id': 'standard',
                'm': 'run',
                'b': <String, Object?>{'schema': 1, 'unknown': 1, 'map': 'x'},
              },
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{
                'id': 'standard',
                'm': 'run',
                'b': <String, Object?>{'rng': 9},
              },
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{
                'id': 'standard',
                'm': 'run',
                'b': <String, Object?>{'rng': 2},
              },
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{
                'id': 'standard',
                'm': 'run',
                'b': <String, Object?>{
                  'schema': 1,
                  'map': 1,
                  'dsp': 1,
                  'rng': 1,
                  'bed': 1,
                },
                'stations': 2,
              },
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'custom', 'm': 'run', 'letters': 10},
            },
          ],
        }),
        jsonEncode(<String, Object?>{
          'e': <Object?>[
            <String, Object?>{
              't': 'd',
              'd': <String, Object?>{'id': 'custom', 'm': 'run', 'fp': 'bad'},
            },
          ],
        }),
      ];
      for (final raw in cases) {
        final result = _readRawJson(raw);
        expect(result.format, 'new');
      }
    });

    test('covers effect adjacency, duplicates and relation conflicts', () {
      final raw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'd',
            'd': <String, Object?>{'id': 'custom', 'm': 'run'},
            'e': <Object?>[
              <String, Object?>{
                't': 'leak',
                'd': <String, Object?>{'l': 1},
              },
              <String, Object?>{
                't': 'leak',
                'd': <String, Object?>{'l': 1},
              },
              <String, Object?>{
                't': 'vol',
                'd': <String, Object?>{'l': 1},
              },
            ],
          },
          <String, Object?>{
            't': 'd',
            'd': <String, Object?>{'id': 'beginner', 'm': 'run'},
            'e': <Object?>[
              <String, Object?>{
                't': 'qsb',
                'd': <String, Object?>{'l': 1},
              },
            ],
          },
        ],
      });
      final result = _readRawJson(raw);
      expect(result.format, 'new');
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'missing' && diagnostic.field == 'adj',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'duplicate' && diagnostic.type == 'leak',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'conflict' && diagnostic.field == 'm',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'conflict' && diagnostic.field == 'id',
        ),
        isTrue,
      );
    });
  });

  group('requirements, issues and unknown paths', () {
    test('covers requirement reader branches', () {
      final cases = <Map<String, Object?>>[
        <String, Object?>{
          't': 'o',
          'd': <String, Object?>{'cs': 'ABC'},
          'req': <Object?>[],
        },
        <String, Object?>{
          't': 'o',
          'd': <String, Object?>{'cs': 'ABC'},
          'req': <String, Object?>{},
        },
        <String, Object?>{
          't': 'o',
          'd': <String, Object?>{'cs': 'ABC'},
          'req': <String, Object?>{
            'z': <Object?>['chart'],
          },
        },
        <String, Object?>{
          't': 'o',
          'd': <String, Object?>{'cs': 'ABC'},
          'req': <String, Object?>{
            'c': <Object?>['chart'],
          },
        },
        <String, Object?>{
          't': 'r',
          'd': <String, Object?>{},
          'req': <String, Object?>{'c': <Object?>[]},
        },
        <String, Object?>{
          't': 'r',
          'd': <String, Object?>{},
          'req': <String, Object?>{
            'c': <Object?>['Bad!'],
          },
        },
        <String, Object?>{
          't': 'r',
          'd': <String, Object?>{},
          'req': <String, Object?>{
            'c': <Object?>['chart', 'chart'],
          },
        },
      ];
      for (final element in cases) {
        final result = _readRawJson(
          jsonEncode(<String, Object?>{
            'e': <Object?>[element],
          }),
        );
        expect(result.format, 'new');
      }
    });

    test('maps lexer issues to scoped diagnostics', () {
      final long = 'a' * 129;
      final scopedRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'r',
            'd': <String, Object?>{},
            'req': <String, Object?>{
              'c': <Object?>[long],
            },
          },
          <String, Object?>{
            't': 'r',
            'd': <String, Object?>{},
            'req': <String, Object?>{
              'c': <Object?>[1.5],
            },
          },
        ],
        'z': long,
      });
      final scoped = _readRawJson(scopedRaw);
      expect(scoped.format, 'new');
      expect(
        scoped.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'limit' && diagnostic.path == '/z',
        ),
        isTrue,
      );

      final intRaw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'v',
            'd': <String, Object?>{'sc': 1.5},
          },
          <String, Object?>{
            't': 's',
            'd': <String, Object?>{'dm': 1.5},
          },
          <String, Object?>{
            't': 'c',
            'd': <String, Object?>{'qs': 1.5},
          },
          <String, Object?>{
            't': 'd',
            'd': <String, Object?>{'pv': 1.5},
          },
        ],
      });
      final typed = _readRawJson(intRaw);
      expect(typed.format, 'new');
      expect(
        typed.diagnostics
            .where((diagnostic) => diagnostic.reason == 'malformed')
            .length,
        greaterThanOrEqualTo(4),
      );
    });

    test('validates unknown element shells and nested children', () {
      final raw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'chart',
            'd': 'x',
            'e': <Object?>[],
            'req': <Object?>[],
          },
          <String, Object?>{'t': 'mystery'},
          <String, Object?>{
            't': 'foo',
            'd': <String, Object?>{},
            'e': <Object?>[1, <String, Object?>{}],
          },
        ],
      });
      final result = _readRawJson(raw);
      expect(result.format, 'new');
      expect(
        result.diagnostics
            .where((diagnostic) => diagnostic.reason == 'unknown_type')
            .length,
        3,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'malformed' && diagnostic.field == 'e',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'missing' && diagnostic.field == 'd',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'malformed' && diagnostic.field == 'req',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'malformed' && diagnostic.field == 't',
        ),
        isTrue,
      );
    });
  });

  group('owner rules, input and metadata helpers', () {
    test('covers owner-specific semantic branches', () {
      final raw = jsonEncode(<String, Object?>{
        'e': <Object?>[
          <String, Object?>{
            't': 'r',
            'd': <String, Object?>{
              'sc': 1,
              'q': 1,
              'ok': 1,
              'ce': 1,
              'ee': 1,
              'es': 1,
              'ts': 1,
              'er': 'x',
            },
          },
          <String, Object?>{
            't': 'c',
            'd': <String, Object?>{'pf': 'future'},
          },
          <String, Object?>{
            't': 'v',
            'd': <String, Object?>{'cs': 'bad sign'},
          },
          <String, Object?>{'t': 'p', 'd': <String, Object?>{}},
        ],
      });
      final result = _readRawJson(raw);
      expect(result.format, 'new');
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'malformed' && diagnostic.field == 'cs',
        ),
        isTrue,
      );
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'missing' && diagnostic.field == 'l',
        ),
        isTrue,
      );
    });

    test('covers input extraction formats and candidate branches', () {
      const sample =
          'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';
      expect(
        ShareProtocolInputReader.readUrl('https://example.com/').format,
        'unreadable',
      );
      final conflict = ShareProtocolInputReader.readUrl(
        'https://example.com/#s=a&s=b',
      );
      expect(conflict.diagnostics.first.reason, 'conflict');
      expect(
        ShareProtocolInputReader.readUrl('https://s.ssbrunner.com/#s=$sample')
            .format,
        'new',
      );
      expect(
        ShareProtocolInputReader.readText('https://s.ssbrunner.com/#s=$sample')
            .format,
        'new',
      );
      expect(ShareProtocolInputReader.readText('').format, 'unreadable');
      expect(ShareProtocolInputReader.readPaste(' !! ').format, 'unreadable');
      final legacy1 = _tokenForRawJson('{"v":1,"gv":1,"pf":"practice"}');
      final legacy2 = _tokenForRawJson('{"v":2,"gv":1,"pf":"practice"}');
      expect(
        ShareProtocolInputReader.readUrl('https://x/#v2=$legacy2').format,
        'legacy',
      );
      expect(
        ShareProtocolInputReader.readText('SSB-CHALLENGE-v1:$legacy1').format,
        'legacy',
      );
      final urls = <String>[
        'https://a.example/#share=$sample',
        'https://b.example/#v2=$legacy2',
        'https://c.example/#v1=$legacy1',
        'https://d.example/#s=$sample',
        'https://e.example/?challenge=v1:$legacy1',
      ].join(' ');
      final candidates = ShareProtocolInputReader.readText('see $urls');
      expect(candidates.readable, isTrue);
      expect(
        ShareProtocolInputReader.readText('http://x/#s=$sample').format,
        'new',
      );
    });

    test('covers legacy raw values, schema metadata and context helpers', () {
      final node = ShareJsonLexer(
        '{"b":true,"f":false,"n":null,"num":1.5,"s":"x","a":[1,true]}',
      ).parseDocument();
      final raw = shareRawFromJsonNode(node);
      expect(raw['b'], isTrue);
      expect(raw['f'], isFalse);
      expect(raw['n'], isNull);
      expect(raw['num'], '1.5');
      expect(raw['a'], <Object?>[1, true]);
      expect(ShareProtocolSchema.version, greaterThan(0));
      expect(ShareProtocolSchema.states, isA<Map<String, Object?>>());
      final result = ShareProtocolResult()
        ..summary = 'supported'
        ..validity = 'verified'
        ..support = 'full';
      expect(result.toParseJson(), <String, Object?>{
        'summary': 'supported',
        'validity': 'verified',
        'support': 'full',
      });
      final ctx = ShareReadContext(ShareProtocolEnvironment.firstPhaseReader());
      expect(ctx.duplicateDataOps('unlisted'), <String>['d', 's', 'c']);
      final parent = ShareProtocolElement('d', '/e/0', <String, Object?>{});
      final child = ShareProtocolElement(
        'qsb',
        '/e/0/e/0',
        <String, Object?>{},
      );
      ctx
        ..register(parent)
        ..register(child);
      expect(ctx.elementForPath('/e/0/e/0/d/l')?.path, '/e/0/e/0');
    });
  });
}
