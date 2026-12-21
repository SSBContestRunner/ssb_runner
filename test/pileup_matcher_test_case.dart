import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/callsign_parts.dart';
import 'package:ssb_runner/contest_run/pileup_matcher.dart';

void main() {
  const diagnosticPileup = ['AB4LD', '2M0NZB', 'K7ZZ', 'WW7XX'];

  group('parseCallsignParts', () {
    test('extracts base callsign and suffix for plain and slash callsigns', () {
      expect(
        parseCallsignParts('2M0NZB'),
        isA<CallsignParts>()
            .having((p) => p.full, 'full', '2M0NZB')
            .having((p) => p.base, 'base', '2M0NZB')
            .having((p) => p.suffix, 'suffix', 'NZB'),
      );
      expect(
        parseCallsignParts('S50P'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', 'S50P')
            .having((p) => p.suffix, 'suffix', 'P'),
      );
      expect(
        parseCallsignParts('2E0KDT/P'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', '2E0KDT')
            .having((p) => p.suffix, 'suffix', 'KDT'),
      );
      expect(
        parseCallsignParts('7N1BHO/1'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', '7N1BHO')
            .having((p) => p.suffix, 'suffix', 'BHO'),
      );
      expect(
        parseCallsignParts('9A/LZ7X'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', 'LZ7X')
            .having((p) => p.suffix, 'suffix', 'X'),
      );
      expect(
        parseCallsignParts('9A/S51TA/P'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', 'S51TA')
            .having((p) => p.suffix, 'suffix', 'TA'),
      );
      expect(
        parseCallsignParts('CE3/M0BLF/7'),
        isA<CallsignParts>()
            .having((p) => p.base, 'base', 'M0BLF')
            .having((p) => p.suffix, 'suffix', 'BLF'),
      );
    });
  });

  group('matchPileupCallsign in multi-station pile-up', () {
    test('exact match wins for primary and non-primary callers', () {
      expect(
        matchPileupCallsign(
          submit: 'AB4LD',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchExact>().having((m) => m.callsign, 'callsign', 'AB4LD'),
      );
      expect(
        matchPileupCallsign(
          submit: '2m0nzb',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchExact>().having((m) => m.callsign, 'callsign', '2M0NZB'),
      );
    });

    test('unique suffix selects non-primary caller (ZB -> 2M0NZB)', () {
      expect(
        matchPileupCallsign(
          submit: 'ZB',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
    });

    test('unique prefix selects non-primary caller', () {
      expect(
        matchPileupCallsign(
          submit: 'WW7',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          'WW7XX',
        ),
      );
    });

    test('unique contiguous substring selects non-primary caller', () {
      expect(
        matchPileupCallsign(
          submit: '0NZ',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
    });

    test('prefix/suffix tier takes priority over interior substring', () {
      expect(
        matchPileupCallsign(
          submit: 'AB',
          pileupCallsigns: const ['K1AB2', 'AB4LD'],
          primaryCallsign: 'K1AB2',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          'AB4LD',
        ),
      );
    });

    test('bounded LCS typo tolerance selects unique near-full copy', () {
      expect(
        matchPileupCallsign(
          submit: '2M0NZD',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
    });

    test('short non-substring like NN does not falsely fuzzy-match', () {
      expect(
        matchPileupCallsign(
          submit: 'NN',
          pileupCallsigns: const ['N8NCP', 'N0CU', 'N5LZI', 'W5CSM'],
          primaryCallsign: 'N8NCP',
        ),
        isA<PileupMatchNone>(),
      );
    });

    test(
      'single character matches the first or last letter, not the middle',
      () {
        expect(
          matchPileupCallsign(
            submit: 'Y',
            pileupCallsigns: const ['YB1JYL', 'DH8GHH', 'JE2OVG', 'KC3WX'],
            primaryCallsign: 'YB1JYL',
          ),
          isA<PileupMatchPartial>().having(
            (m) => m.callsign,
            'callsign',
            'YB1JYL',
          ),
        );
        // P is the first letter of PY2PIC, so it selects that caller.
        expect(
          matchPileupCallsign(
            submit: 'P',
            pileupCallsigns: const ['UR3RAA', 'PY2PIC', 'K7ZZ', 'KA2LIM'],
            primaryCallsign: 'UR3RAA',
          ),
          isA<PileupMatchPartial>().having(
            (m) => m.callsign,
            'callsign',
            'PY2PIC',
          ),
        );
        // B is the last letter of 2M0NZB, so it selects that caller.
        expect(
          matchPileupCallsign(
            submit: 'B',
            pileupCallsigns: diagnosticPileup,
            primaryCallsign: 'AB4LD',
          ),
          isA<PileupMatchPartial>().having(
            (m) => m.callsign,
            'callsign',
            '2M0NZB',
          ),
        );
        // A middle letter never matches on its own (N is interior to 2M0NZB).
        expect(
          matchPileupCallsign(
            submit: 'N',
            pileupCallsigns: diagnosticPileup,
            primaryCallsign: 'AB4LD',
          ),
          isA<PileupMatchNone>(),
        );
      },
    );

    test('single character uses the core callsign, not the /P modifier', () {
      expect(
        matchPileupCallsign(
          submit: 'T',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2E0KDT/P',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'P',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchNone>(),
        reason: 'the portable modifier must not make P match',
      );
      for (final letter in const ['9', 'L', 'X']) {
        expect(
          matchPileupCallsign(
            submit: letter,
            pileupCallsigns: const ['AB4LD', '9A/LZ7X', 'K7ZZ'],
            primaryCallsign: 'AB4LD',
          ),
          isA<PileupMatchPartial>().having(
            (m) => m.callsign,
            'callsign',
            '9A/LZ7X',
          ),
          reason: '$letter must match 9A/LZ7X',
        );
      }
      // A digit can match the first character.
      expect(
        matchPileupCallsign(
          submit: '9',
          pileupCallsigns: const ['AB4LD', '9A44FF', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '9A44FF',
        ),
      );
    });

    test(
      'single-character hits are equally weighted across suffix lengths',
      () {
        expect(
          matchPileupCallsign(
            submit: 'P',
            pileupCallsigns: const ['S50P', 'N8NCP', 'PY2PIC'],
            primaryCallsign: 'S50P',
          ),
          isA<PileupMatchAmbiguous>().having(
            (m) => m.candidates,
            'candidates',
            ['S50P', 'N8NCP', 'PY2PIC'],
          ),
        );
      },
    );

    test('exact 1-letter callsign suffix matches non-primary caller', () {
      // PY2PIC (first letter) and S50P (last letter) tie at the same tier.
      expect(
        matchPileupCallsign(
          submit: 'P',
          pileupCallsigns: const ['UR3RAA', 'PY2PIC', 'S50P', 'KA2LIM'],
          primaryCallsign: 'UR3RAA',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          'PY2PIC',
          'S50P',
        ]),
      );
      expect(
        matchPileupCallsign(
          submit: 'X',
          pileupCallsigns: const ['AB4LD', '9A/LZ7X', 'K7ZZ', '2M0NZB'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '9A/LZ7X',
        ),
      );
      // Colliding 1-letter suffixes or primary prefix report ambiguous.
      expect(
        matchPileupCallsign(
          submit: 'X',
          pileupCallsigns: const ['AB4LD', 'K1X', '9A/LZ7X', '2M0NZB'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          'K1X',
          '9A/LZ7X',
        ]),
      );
      expect(
        matchPileupCallsign(
          submit: 'P',
          pileupCallsigns: const ['PY2PIC', 'S50P', 'UR3RAA', 'KA2LIM'],
          primaryCallsign: 'PY2PIC',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          'PY2PIC',
          'S50P',
        ]),
      );
    });

    test('narrowed subset allows single-character disambiguation', () {
      expect(
        matchPileupCallsign(
          submit: 'W',
          pileupCallsigns: const ['K7ZZ', 'W7ZZ'],
          primaryCallsign: 'K7ZZ',
          scope: const PileupScope(isNarrowedSubset: true),
        ),
        isA<PileupMatchPartial>().having((m) => m.callsign, 'callsign', 'W7ZZ'),
      );
      expect(
        matchPileupCallsign(
          submit: 'B',
          pileupCallsigns: const ['2M0NZA', '2M0NZB'],
          primaryCallsign: '2M0NZA',
          scope: const PileupScope(isNarrowedSubset: true),
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
    });

    test('slash callsigns match core suffix at edge tier', () {
      expect(
        matchPileupCallsign(
          submit: 'KDT',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'K7ZZ', 'WW7XX'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2E0KDT/P',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'TA',
          pileupCallsigns: const ['AB4LD', '9A/S51TA/P', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '9A/S51TA/P',
        ),
      );
      // Collision with another caller's prefix is ambiguous rather than stolen.
      expect(
        matchPileupCallsign(
          submit: 'DT',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'DT1AA'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          '2E0KDT/P',
          'DT1AA',
        ]),
      );
      // Base callsign without /P is partial (not exact) so /P is not skipped.
      expect(
        matchPileupCallsign(
          submit: '2E0KDT',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2E0KDT/P',
        ),
      );
    });

    test('3+ letter suffix tolerates 1-character typo', () {
      expect(
        matchPileupCallsign(
          submit: 'NZD',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'KDX',
          pileupCallsigns: const ['AB4LD', '2E0KDT/P', 'K7ZZ'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2E0KDT/P',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'NZD',
          pileupCallsigns: const ['AB4LD', '2M0NZB', 'W1NZG'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          '2M0NZB',
          'W1NZG',
        ]),
      );
    });

    test('single character prefixing multiple callers is ambiguous', () {
      expect(
        matchPileupCallsign(
          submit: 'N',
          pileupCallsigns: const ['N8NCP', 'N0CU', 'N5LZI', 'W5CSM'],
          primaryCallsign: 'N8NCP',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          'N8NCP',
          'N0CU',
          'N5LZI',
        ]),
      );
    });

    test('multi-character tie reports ambiguous matching subset', () {
      expect(
        matchPileupCallsign(
          submit: 'ZZ',
          pileupCallsigns: const ['AB4LD', 'K7ZZ', 'W7ZZ', 'N1AA'],
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchAmbiguous>().having((m) => m.candidates, 'candidates', [
          'K7ZZ',
          'W7ZZ',
        ]),
      );
    });

    test('wildly wrong copy returns none', () {
      expect(
        matchPileupCallsign(
          submit: 'X9ZZZZ',
          pileupCallsigns: diagnosticPileup,
          primaryCallsign: 'AB4LD',
        ),
        isA<PileupMatchNone>(),
      );
    });
  });

  group('matchPileupCallsign in single-station round', () {
    test('preserves prefix, suffix and mismatch rules for single caller', () {
      expect(
        matchPileupCallsign(
          submit: 'B',
          pileupCallsigns: const ['B100IARU'],
          primaryCallsign: 'B100IARU',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          'B100IARU',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'ZB',
          pileupCallsigns: const ['2M0NZB'],
          primaryCallsign: '2M0NZB',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2M0NZB',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'P',
          pileupCallsigns: const ['S50P'],
          primaryCallsign: 'S50P',
        ),
        isA<PileupMatchPartial>().having((m) => m.callsign, 'callsign', 'S50P'),
      );
      expect(
        matchPileupCallsign(
          submit: 'KDT',
          pileupCallsigns: const ['2E0KDT/P'],
          primaryCallsign: '2E0KDT/P',
        ),
        isA<PileupMatchPartial>().having(
          (m) => m.callsign,
          'callsign',
          '2E0KDT/P',
        ),
      );
      expect(
        matchPileupCallsign(
          submit: 'B',
          pileupCallsigns: const ['2M0NZB'],
          primaryCallsign: '2M0NZB',
        ),
        isA<PileupMatchNone>(),
      );
      expect(
        matchPileupCallsign(
          submit: 'X9ZZZZ',
          pileupCallsigns: const ['B100IARU'],
          primaryCallsign: 'B100IARU',
        ),
        isA<PileupMatchNone>(),
      );
    });
  });
}
