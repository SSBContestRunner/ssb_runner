import 'dart:convert';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

import 'test_support.dart';

Uint8List _encodePackMap(Map<String, Object?> map) =>
    Uint8List.fromList(<int>[...ascii.encode('LBP1'), ...lbc1Encode(map)]);

Map<String, Object?> _smallMap() =>
    asMap(asMap(loadVectors()['packs'])['small']);

Map<String, Object?> _withItem(
  Map<String, Object?> pack,
  int index,
  Map<String, Object?> changes,
) {
  final copy = Map<String, Object?>.of(pack);
  final items = <Object?>[
    for (final item in asList(pack['items']))
      Map<String, Object?>.of(asMap(item)),
  ];
  items[index] = Map<String, Object?>.of(asMap(items[index])..addAll(changes));
  copy['items'] = items;
  return copy;
}

void main() {
  group('RankedPack strict validation', () {
    test('rejects bad magic, truncation and trailing bytes', () {
      final pack = packFromVectors(loadVectors(), 'small');
      final bytes = pack.encodeBytes();
      final badMagic = Uint8List.fromList(bytes)..[0] = 0x00;
      expect(() => RankedPack.decodeBytes(badMagic), throwsFormatException);
      expect(
        () => RankedPack.decodeBytes(Uint8List.sublistView(bytes, 0, 10)),
        throwsFormatException,
      );
      expect(
        () => RankedPack.decodeBytes(Uint8List.fromList(<int>[...bytes, 0])),
        throwsFormatException,
      );
      expect(() => RankedPack.decodeBytes(Uint8List(0)), throwsFormatException);
    });

    test('rejects missing and extra fields', () {
      final base = _smallMap();
      final missing = Map<String, Object?>.of(base)..remove('maxScore');
      expect(
        () => RankedPack.decodeBytes(_encodePackMap(missing)),
        throwsFormatException,
      );
      final extra = Map<String, Object?>.of(base)..['poolEpoch'] = 1;
      expect(
        () => RankedPack.decodeBytes(_encodePackMap(extra)),
        throwsFormatException,
      );
    });

    test('rejects structural mismatches', () {
      final base = _smallMap();
      final mutations = <String, Map<String, Object?>>{
        'packLength': Map<String, Object?>.of(base)..['packLength'] = 7,
        'ordinal': _withItem(base, 1, <String, Object?>{'ordinal': 2}),
        'packFormat': Map<String, Object?>.of(base)
          ..['packFormat'] = 'lb.pack.v2',
        'contestId': Map<String, Object?>.of(base)..['contestId'] = 'OTHER',
        'modeId': Map<String, Object?>.of(base)..['modeId'] = 'sp',
        'difficultyId': Map<String, Object?>.of(base)
          ..['difficultyId'] = 'easy',
        'durationSeconds': Map<String, Object?>.of(base)
          ..['durationSeconds'] = 900,
        'rulesetVersion': Map<String, Object?>.of(base)..['rulesetVersion'] = 0,
        'contentVersion': Map<String, Object?>.of(base)
          ..['contentVersion'] = '',
        'stationContinent': Map<String, Object?>.of(base)
          ..['stationContinent'] = 'XX',
        'variantNonce': Map<String, Object?>.of(base)
          ..['variantNonce'] = 'ABCDEF',
        'maxScore': Map<String, Object?>.of(base)..['maxScore'] = 85,
        'itemContinent': _withItem(base, 0, <String, Object?>{
          'continent': 'XX',
        }),
        'itemPrefix': _withItem(base, 0, <String, Object?>{'prefix': 'ja1'}),
        'itemCallsign': _withItem(base, 0, <String, Object?>{
          'callsign': 'ja1abc',
        }),
        'itemExchange': _withItem(base, 0, <String, Object?>{
          'exchange': '001',
        }),
        'negativeMinServe': _withItem(base, 0, <String, Object?>{
          'minServeMs': -1,
        }),
        'minAnswerEqualsMinServe': _withItem(base, 0, <String, Object?>{
          'minAnswerMs': 1200,
        }),
        'minServeTooLarge': _withItem(base, 0, <String, Object?>{
          'minServeMs': 600001,
        }),
        'emptyItems': Map<String, Object?>.of(base)
          ..['items'] = <Object?>[]
          ..['packLength'] = 0
          ..['maxScore'] = 0,
      };
      for (final entry in mutations.entries) {
        expect(
          () => RankedPack.decodeBytes(_encodePackMap(entry.value)),
          throwsFormatException,
          reason: entry.key,
        );
      }
    });

    test('rejects wrong JSON field types', () {
      final base = _smallMap();
      final bad = Map<String, Object?>.of(base)..['packLength'] = '6';
      expect(() => RankedPack.fromJson(bad), throwsFormatException);
    });

    test('keeps legacy duplicate truth callsigns decodable but flags them', () {
      final vectors = loadVectors();
      final legacy = packFromVectors(vectors, 'legacy');
      expect(legacy.hasUniqueTruthCallsigns, isFalse);
      expect(legacy.items[0].callsign, 'K1ABC');
      expect(legacy.items[1].callsign, 'K1ABC');
      expect(() => ensureUniqueTruthCallsigns(legacy), throwsFormatException);

      final small = packFromVectors(vectors, 'small');
      expect(small.hasUniqueTruthCallsigns, isTrue);
      expect(() => ensureUniqueTruthCallsigns(small), returnsNormally);
    });

    test('constructor validates invariants and exposes helpers', () {
      final vectors = loadVectors();
      final pack = packFromVectors(vectors, 'small');
      expect(pack.packLength, 6);
      expect(pack.items.length, 6);
      expect(pack.packFormat, kPackFormat);
      expect(
        computePackMaxScore(
          stationContinent: pack.stationContinent,
          items: pack.items,
        ),
        pack.maxScore,
      );
      expect(
        () => const PackItem(
          ordinal: 0,
          callsign: 'ja1abc',
          exchange: '1',
          prefix: 'JA1',
          continent: 'AS',
          minServeMs: 1200,
          minAnswerMs: 600,
        ),
        returnsNormally,
      );
      final bad = PackItem.fromJson(<String, Object?>{
        'ordinal': 0,
        'callsign': 'JA1ABC',
        'exchange': '1',
        'prefix': 'JA1',
        'continent': 'AS',
        'minServeMs': 1200,
        'minAnswerMs': 600,
      });
      expect(
        () => RankedPack(
          maxScore: 1,
          items: <PackItem>[bad],
          stationContinent: 'AS',
          variantNonce: 'x',
        ),
        throwsFormatException,
      );
    });
  });
}
