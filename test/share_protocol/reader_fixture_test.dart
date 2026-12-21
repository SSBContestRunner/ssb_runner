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

void _checkParse(Map<String, Object?> expected, ShareProtocolResult result) {
  final parse = expected['parse']! as Map<String, Object?>;
  expect(result.summary, parse['summary'], reason: expected['id']! as String);
  expect(result.validity, parse['validity']);
  expect(result.support, parse['support']);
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
          _checkParse(expected, result);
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

      final many = List<String>.filled(17, 'SSB-SHARE:abc').join(' ');
      final candidates = ShareProtocolInputReader.readPaste(many);
      expect(candidates.diagnostics.single.reason, 'limit');
      expect(candidates.canForward, isTrue);
      expect(candidates.diagnostics.single.affectedOperations, isEmpty);
    });
  });
}
