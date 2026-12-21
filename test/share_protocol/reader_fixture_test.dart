import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_codec.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_input.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_legacy.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';

Map<String, Object?> _readJson(String path) {
  return jsonDecode(File(path).readAsStringSync())! as Map<String, Object?>;
}

void _checkParse(
  Map<String, Object?> expected,
  ShareProtocolResult result,
  String id,
) {
  final parse = expected['parse']! as Map<String, Object?>;
  expect(result.summary, parse['summary'], reason: id);
  expect(result.validity, parse['validity'], reason: id);
  expect(result.support, parse['support'], reason: id);
}

void _checkDiagnostics(List<Object?> expected, ShareProtocolResult result) {
  final actual = result.diagnostics
      .map((diagnostic) => diagnostic.toJson())
      .toList(growable: false);
  expect(actual, equals(expected));
}

void _checkDisplay(Map<String, Object?>? expected, ShareProtocolResult result) {
  if (expected == null) return;
  expected.forEach((key, value) {
    final actual = result.display[key];
    if (value is num && actual is num) {
      expect(actual.toDouble(), closeTo(value.toDouble(), 1e-9), reason: key);
    } else {
      expect(actual, equals(value), reason: key);
    }
  });
}

String _tokenForRawJson(String rawJson) {
  final compressed = ZLibEncoder(raw: true).convert(utf8.encode(rawJson));
  return base64Url.encode(compressed).replaceAll('=', '');
}

void main() {
  group('samples and mutations', () {
    for (final file in <String>['samples.json', 'mutations.json']) {
      final fixture = _readJson('test/fixtures/share_protocol/$file');
      final cases =
          (fixture[file == 'samples.json' ? 'samples' : 'cases']!
                  as List<Object?>)
              .cast<Map<String, Object?>>();
      for (final item in cases) {
        test('${item['id']} matches fixture', () {
          final token = item['token']! as String;
          final expected = item['expected']! as Map<String, Object?>;
          final result = ShareProtocolReader.readToken(token);
          expect(result.format, 'new');
          expect(result.token, token);
          _checkParse(expected, result, item['id']! as String);
          _checkDiagnostics(expected['diagnostics']! as List<Object?>, result);
          expect(result.operations, equals(expected['operations']));
          expect(result.canForward, expected['canForward']);
          expect(result.phase1, equals(expected['phase1']));
          _checkDisplay(expected['display'] as Map<String, Object?>?, result);
        });
      }
    }
  });

  group('history', () {
    final fixture = _readJson('test/fixtures/share_protocol/history.json');
    final cases = (fixture['cases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    for (final item in cases) {
      test('${item['id']} matches fixture', () {
        final raw =
            jsonDecode(item['rawJson']! as String)! as Map<String, Object?>;
        final expected = item['expected']! as Map<String, Object?>;
        final format = item['format']! as String;
        final result = ShareLegacyAdapter.fromRaw(
          raw,
          markerVersion: format,
          behaviorId: item['behaviorId'] as String?,
        );
        final legacy = result.legacy!;
        expect(legacy.conclusion, expected['conclusion']);
        expect(legacy.readable, expected['readable']);
        expect(legacy.executable, expected['executable']);
        expect(legacy.missing, expected['missing']);
        expect(result.diagnostics.first.reason, expected['reason']);
      });
    }
  });

  group('strict extraction', () {
    final fixture = _readJson(
      'test/fixtures/share_protocol/strict_inputs.json',
    );
    final cases = (fixture['cases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    for (final item in cases) {
      final kind = item['kind']! as String;
      if (kind != 'token' &&
          kind != 'url' &&
          kind != 'text' &&
          kind != 'carrier') {
        continue;
      }
      test('${item['id']} matches strict fixture', () {
        final input = item['input']! as Map<String, Object?>;
        final expected = item['expected']! as Map<String, Object?>;
        final ShareProtocolResult result;
        if (kind == 'token') {
          final text = input['text'] as String?;
          final marker = input['marker'] as String?;
          final token = text != null
              ? text.replaceFirst('SSB-CHALLENGE-v1:', '')
              : input['token']! as String;
          result = ShareProtocolReader.readToken(
            token,
            markerVersion: text != null && text.startsWith('SSB-CHALLENGE-v1:')
                ? 'v1'
                : marker,
          );
        } else if (kind == 'url') {
          result = ShareProtocolInputReader.readUrl(input['url']! as String);
        } else if (kind == 'text') {
          result = ShareProtocolInputReader.readText(input['text']! as String);
        } else {
          final verdict = ShareProtocolCodec.checkCarrier(
            input['carrier']! as String,
            input['tokenChars']! as int,
          );
          final diagnostic = verdict.diagnostic;
          expect(verdict.forwardable, expected['forwardable']);
          if (expected['reason'] == 'none') {
            expect(diagnostic, isNull);
          } else {
            expect(diagnostic!.path, expected['minimalErrorScope']);
            expect(diagnostic.reason, expected['reason']);
            expect(
              diagnostic.affectedOperations,
              expected['affectedOperations'],
            );
          }
          return;
        }
        if (expected['reason'] == 'none') {
          expect(result.diagnostics, isEmpty, reason: item['id']! as String);
          expect(result.canForward, expected['forwardable']);
          expect(result.readable, isTrue);
          return;
        }
        expect(result.canForward, expected['forwardable']);
        expect(result.diagnostics, isNotEmpty, reason: item['id']! as String);
        final diagnostic = result.diagnostics.first;
        expect(
          diagnostic.path,
          expected['minimalErrorScope'],
          reason: item['id']! as String,
        );
        expect(
          diagnostic.reason,
          expected['reason'],
          reason: item['id']! as String,
        );
        expect(diagnostic.affectedOperations, expected['affectedOperations']);
      });
    }
  });

  group('synthetic limits and environments', () {
    final environmentFixture = _readJson(
      'test/fixtures/share_protocol/environments.json',
    );
    final envJson =
        (environmentFixture['environments']! as List<Object?>).first!
            as Map<String, Object?>;

    test('environment fixture loads first-phase reader capabilities', () {
      final env = ShareProtocolEnvironment.fromJson(envJson);
      expect(env.supportedGenerators, contains(2));
      expect(env.supportedCapabilities, isEmpty);
      expect(env.supportedTypes, contains('qsb'));
      expect(env.supportedTypes, isNot(contains('chart')));
    });

    test('synthetic jsonSize over limit is fatal limit', () {
      final raw = '{"e":[]}${' ' * 2048}';
      final result = ShareProtocolReader.readToken(_tokenForRawJson(raw));
      expect(result.format, 'unreadable');
      expect(result.diagnostics.single.reason, 'limit');
      expect(result.canForward, isFalse);
    });

    test('synthetic element count over 32 is fatal limit', () {
      final elements = List<String>.filled(33, '{"t":"o","d":{"cs":"A"}}');
      final raw = '{"e":[${elements.join(',')}]}';
      final result = ShareProtocolReader.readToken(_tokenForRawJson(raw));
      expect(result.format, 'unreadable');
      expect(result.diagnostics.single.reason, 'limit');
    });

    test('synthetic oversized string forwards but blocks data operations', () {
      final value = 'A' * 129;
      final raw = '{"e":[{"t":"o","d":{"cs":"$value"}}]}';
      final result = ShareProtocolReader.readToken(_tokenForRawJson(raw));
      expect(result.canForward, isTrue);
      expect(
        result.diagnostics.any(
          (diagnostic) =>
              diagnostic.reason == 'limit' && diagnostic.path == '/e/0/d/cs',
        ),
        isTrue,
      );
    });

    test('paste byte limit and candidate limit are enforced', () {
      final oversized = ShareProtocolInputReader.readPaste('x' * 65537);
      expect(oversized.diagnostics.single.reason, 'limit');
      expect(oversized.canForward, isFalse);

      final many = List<String>.generate(
        17,
        (index) => 'SSB-SHARE:token$index',
      ).join(' ');
      final candidates = ShareProtocolInputReader.readPaste(many);
      expect(candidates.diagnostics.single.reason, 'limit');
      expect(candidates.canForward, isTrue);
      expect(candidates.diagnostics.single.affectedOperations, isEmpty);
    });

    test('json size accepts 2048 bytes and rejects 2049 bytes', () {
      const base = '{"e":[{"t":"o","d":{"cs":"A"}}]}';
      final atMax = base + ' ' * (2048 - base.length);
      final accepted = ShareProtocolReader.readToken(_tokenForRawJson(atMax));
      expect(accepted.format, 'new');
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final over = base + ' ' * (2049 - base.length);
      final rejected = ShareProtocolReader.readToken(_tokenForRawJson(over));
      expect(rejected.format, 'unreadable');
      expect(rejected.diagnostics.single.reason, 'limit');
      expect(rejected.diagnostics.single.path, '/');
      expect(rejected.canForward, isFalse);
    });

    test('json container depth accepts 12 and rejects 13', () {
      String nested(int arrays) =>
          '{"e":[{"t":"o","d":{"cs":"A"},"x":${'[' * arrays}0${']' * arrays}}]}';
      final accepted = ShareProtocolReader.readToken(
        _tokenForRawJson(nested(9)),
      );
      expect(accepted.format, 'new');
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(
        _tokenForRawJson(nested(10)),
      );
      expect(rejected.format, 'unreadable');
      expect(rejected.diagnostics.single.reason, 'limit');
      expect(rejected.canForward, isFalse);
    });

    test('element depth accepts 4 and rejects 5', () {
      String chain(int depth) {
        var node = '{"t":"xk","d":{}}';
        for (var index = 1; index < depth; index++) {
          node = '{"t":"xk","d":{},"e":[$node]}';
        }
        return '{"e":[$node]}';
      }

      final accepted = ShareProtocolReader.readToken(
        _tokenForRawJson(chain(4)),
      );
      expect(accepted.format, 'new');
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(
        _tokenForRawJson(chain(5)),
      );
      expect(rejected.format, 'unreadable');
      expect(rejected.diagnostics.single.reason, 'limit');
      expect(rejected.canForward, isFalse);
    });

    test('element count accepts 32 and rejects 33', () {
      String raw(int count) =>
          '{"e":[${List<String>.filled(count, '{"t":"o","d":{"cs":"A"}}').join(',')}]}';
      final accepted = ShareProtocolReader.readToken(_tokenForRawJson(raw(32)));
      expect(accepted.format, 'new');
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(_tokenForRawJson(raw(33)));
      expect(rejected.format, 'unreadable');
      expect(rejected.diagnostics.single.reason, 'limit');
      expect(rejected.canForward, isFalse);
    });

    test('string bytes accept 128 and reject 129 at the field', () {
      String raw(int length) =>
          '{"e":[{"t":"v","d":{"sc":1,"q":1,"ok":1,"es":60,"av":"${'A' * length}"}}]}';
      final accepted = ShareProtocolReader.readToken(
        _tokenForRawJson(raw(128)),
      );
      expect(
        accepted.diagnostics.where(
          (diagnostic) =>
              diagnostic.reason == 'limit' && diagnostic.path == '/e/0/d/av',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(
        _tokenForRawJson(raw(129)),
      );
      final limit = rejected.diagnostics.singleWhere(
        (diagnostic) =>
            diagnostic.reason == 'limit' && diagnostic.path == '/e/0/d/av',
      );
      expect(limit.affectedOperations, <String>['view']);
      expect(rejected.canForward, isTrue);
    });

    test('object keys accept 32 bytes and reject 33 bytes', () {
      final atMax = '{"e":[{"t":"o","d":{"cs":"A"}}],"${'k' * 32}":1}';
      final accepted = ShareProtocolReader.readToken(_tokenForRawJson(atMax));
      expect(accepted.format, 'new');
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final over = '{"e":[{"t":"o","d":{"cs":"A"}}],"${'k' * 33}":1}';
      final rejected = ShareProtocolReader.readToken(_tokenForRawJson(over));
      expect(rejected.format, 'unreadable');
      expect(rejected.diagnostics.single.reason, 'limit');
      expect(rejected.diagnostics.single.path, '/');
      expect(rejected.canForward, isFalse);
    });

    test('requirement lists accept 8 per operation and reject 9', () {
      String caps(int count) =>
          List<String>.generate(count, (index) => '"cap$index"').join(',');
      String raw(int count) =>
          '{"e":[{"t":"r","d":{"sc":1,"q":1,"ok":1,"ce":0,"ee":0,"es":60,"ts":1796908800}},'
          '{"t":"s","d":{"c":"CQ-WPX","m":"pileup","a":"us","ph":"mixed","dm":15}},'
          '{"t":"d","d":{"id":"standard","m":"pileup","pv":1,"b":{"schema":1,"map":1,"dsp":1,"rng":1,"bed":1,"time":1}}},'
          '{"t":"c","d":{"qs":77,"as":88,"gv":2,"pf":"practice","pool":"pool1","audio":"voice1","rules":"rules1"},"req":{"c":[${caps(count)}]}}]}';

      final accepted = ShareProtocolReader.readToken(_tokenForRawJson(raw(8)));
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(_tokenForRawJson(raw(9)));
      final limit = rejected.diagnostics.singleWhere(
        (diagnostic) => diagnostic.reason == 'limit',
      );
      expect(limit.path, '/e/3/req/c/8');
      expect(limit.affectedOperations, <String>['c']);
      expect(rejected.canForward, isTrue);
    });

    test('global requirement count accepts 32 and rejects 33', () {
      String caps() => List<String>.generate(8, (i) => '"cap$i"').join(',');
      String raw({required bool over}) {
        final extra = over ? ',"c":[${caps()},"cap8"]' : '';
        return '{"e":['
            '{"t":"r","d":{"sc":1,"q":1,"ok":1,"ce":0,"ee":0,"es":60,"ts":1796908800},"req":{"c":[${caps()}]}},'
            '{"t":"s","d":{"c":"CQ-WPX","m":"pileup","a":"us","ph":"mixed","dm":15},"req":{"c":[${caps()}]}},'
            '{"t":"d","d":{"id":"standard","m":"pileup","pv":1,"b":{"schema":1,"map":1,"dsp":1,"rng":1,"bed":1,"time":1}},"req":{"c":[${caps()}]}},'
            '{"t":"c","d":{"qs":77,"as":88,"gv":2,"pf":"practice","pool":"pool1","audio":"voice1","rules":"rules1"},"req":{"c":[${caps()}]$extra}}'
            ']}';
      }

      final accepted = ShareProtocolReader.readToken(
        _tokenForRawJson(raw(over: false)),
      );
      expect(
        accepted.diagnostics.where(
          (diagnostic) => diagnostic.reason == 'limit',
        ),
        isEmpty,
      );

      final rejected = ShareProtocolReader.readToken(
        _tokenForRawJson(raw(over: true)),
      );
      final limit = rejected.diagnostics.firstWhere(
        (diagnostic) => diagnostic.reason == 'limit',
      );
      expect(limit.path, '/');
      expect(limit.affectedOperations, <String>['c']);
      expect(rejected.canForward, isTrue);
    });

    test('paste accepts 65536 bytes with 16 candidates', () {
      final samples = _readJson('test/fixtures/share_protocol/samples.json');
      final first =
          (samples['samples']! as List<Object?>).first! as Map<String, Object?>;
      final token = first['token']! as String;
      final candidates = <String>[
        'SSB-SHARE:$token',
        for (var i = 0; i < 15; i++) 'SSB-SHARE:bad$i',
      ].join(' ');
      final padded = candidates + ' ' * (65536 - candidates.length);
      expect(utf8.encode(padded).length, 65536);
      final result = ShareProtocolInputReader.readPaste(padded);
      expect(result.format, 'new');
      expect(
        result.diagnostics.where((diagnostic) => diagnostic.reason == 'limit'),
        isEmpty,
      );
    });
  });
}
