import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/callsign_parts.dart';

void main() {
  group('parseCallsignParts', () {
    test('normalizes an empty or whitespace-only callsign', () {
      expect(parseCallsignParts('   ').full, '');
      final parts = parseCallsignParts('');
      expect(parts.base, '');
      expect(parts.suffix, '');
    });

    test('keeps a plain callsign as its own base', () {
      final parts = parseCallsignParts(' k1abc ');

      expect(parts.full, 'K1ABC');
      expect(parts.base, 'K1ABC');
      expect(parts.suffix, 'ABC');
    });

    test('drops a portable suffix from the base', () {
      final parts = parseCallsignParts('2E0KDT/P');

      expect(parts.full, '2E0KDT/P');
      expect(parts.base, '2E0KDT');
      expect(parts.suffix, 'KDT');
    });

    test('drops an area prefix from the base', () {
      final parts = parseCallsignParts('9A/DF2AJ');

      expect(parts.base, 'DF2AJ');
      expect(parts.suffix, 'AJ');
    });

    test('drops both modifiers around the core callsign', () {
      final parts = parseCallsignParts('9A/S51TA/P');

      expect(parts.base, 'S51TA');
      expect(parts.suffix, 'TA');
    });

    test('picks the longest callsign-shaped segment', () {
      final parts = parseCallsignParts('3W2LI/PD9DX');

      expect(parts.base, 'PD9DX');
      expect(parts.suffix, 'DX');
    });

    test('handles a single non-empty segment after a slash', () {
      final parts = parseCallsignParts('/ABC');

      expect(parts.base, 'ABC');
      expect(parts.suffix, '');
    });

    test(
      'falls back to the longest segment when none looks like a callsign',
      () {
        final parts = parseCallsignParts('AB/CDE');

        expect(parts.base, 'CDE');
        expect(parts.suffix, '');
      },
    );

    test('reports no suffix when the base ends with a digit', () {
      expect(parseCallsignParts('W1').suffix, '');
    });

    test('reports no suffix when letters follow a non-letter tail', () {
      expect(parseCallsignParts('K1A-B').suffix, '');
    });
  });
}
