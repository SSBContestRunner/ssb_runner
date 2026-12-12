import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/pileup_matcher.dart';

void main() {
  test('a primary caller missing from the pile-up is searched as well', () {
    final result = matchPileupCallsign(
      submit: 'AB4LD',
      pileupCallsigns: const ['K7ZZ', 'W7ZZ'],
      primaryCallsign: 'AB4LD',
    );

    expect(result, isA<PileupMatchExact>());
    expect((result as PileupMatchExact).callsign, 'AB4LD');
  });

  test('a single caller round still matches its own callsign exactly', () {
    final result = matchPileupCallsign(
      submit: 'AB4LD',
      pileupCallsigns: const ['AB4LD'],
      primaryCallsign: 'AB4LD',
    );

    expect(result, isA<PileupMatchExact>());
    expect((result as PileupMatchExact).callsign, 'AB4LD');
  });

  test('a single caller round keeps the bounded typo rule', () {
    expect(
      matchPileupCallsign(
        submit: 'AB4L',
        pileupCallsigns: const ['AB4LD'],
        primaryCallsign: 'AB4LD',
      ),
      isA<PileupMatchPartial>(),
    );
    expect(
      matchPileupCallsign(
        submit: 'W9QQ',
        pileupCallsigns: const ['AB4LD'],
        primaryCallsign: 'AB4LD',
      ),
      isA<PileupMatchNone>(),
    );
  });
}
