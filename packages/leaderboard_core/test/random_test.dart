import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

void main() {
  test('xoshiro128** matches independent golden values', () {
    final random = LeaderboardRandom.derive(
      questionSeed: 123456789,
      stationContinent: 'AS',
      variantNonce: '5f2c9a7d41b8e6039c4d7a1e8b2f6c05',
      stream: 'select',
    );
    expect(
      <int>[for (var i = 0; i < 8; i++) random.nextUint32()],
      <int>[
        3097773195,
        1850193291,
        2465141829,
        3986557159,
        422602880,
        409782201,
        2727784188,
        1375722957,
      ],
    );
  });

  test('nextInt golden values and bounds', () {
    final random = LeaderboardRandom.derive(
      questionSeed: '42',
      stationContinent: 'NA',
      variantNonce: '00112233445566778899aabbccddeeff',
      stream: 'exchange',
    );
    expect(
      <int>[for (var i = 0; i < 10; i++) random.nextInt(3000) + 1],
      <int>[1515, 171, 2627, 2970, 2219, 1107, 1254, 534, 1379, 1420],
    );
    final bounded = LeaderboardRandom.fromDomain('lb:v1:derived-test');
    for (var i = 0; i < 1000; i++) {
      final value = bounded.nextInt(7);
      expect(value, inInclusiveRange(0, 6));
    }
    expect(() => bounded.nextInt(0), throwsRangeError);
    expect(() => bounded.nextInt(-1), throwsRangeError);
  });

  test('nextUnit matches the independent value', () {
    final random = LeaderboardRandom.fromDomain('lb:v1:derived-test');
    expect(random.nextUnit(), 0.27178637380711734);
    expect(random.nextDouble(), inInclusiveRange(0, 1));
  });

  test('question seed canonicalization and validation', () {
    expect(formatQuestionSeed(123), '123');
    expect(formatQuestionSeed('0123'), '123');
    expect(
      LeaderboardRandom.derive(
        questionSeed: 42,
        stationContinent: 'NA',
        variantNonce: '00112233445566778899aabbccddeeff',
        stream: 'exchange',
      ).nextUint32(),
      LeaderboardRandom.derive(
        questionSeed: '00042',
        stationContinent: 'NA',
        variantNonce: '00112233445566778899aabbccddeeff',
        stream: 'exchange',
      ).nextUint32(),
    );
    expect(() => formatQuestionSeed(-1), throwsArgumentError);
    expect(() => formatQuestionSeed('12a'), throwsArgumentError);
    expect(() => formatQuestionSeed(9007199254740992), throwsArgumentError);
    expect(() => formatQuestionSeed(1.5), throwsArgumentError);
  });

  test('zero state is replaced and short seeds are rejected', () {
    final zero = LeaderboardRandom.fromSeedBytes(List<int>.filled(16, 0));
    final draws = <int>[for (var i = 0; i < 5; i++) zero.nextUint32()];
    expect(draws.any((value) => value != 0), isTrue);
    expect(
      () => LeaderboardRandom.fromSeedBytes(List<int>.filled(15, 0)),
      throwsArgumentError,
    );
  });

  test('shuffle is deterministic per stream', () {
    final first = List<int>.generate(20, (index) => index);
    final second = List<int>.generate(20, (index) => index);
    LeaderboardRandom.derive(
      questionSeed: 7,
      stationContinent: 'EU',
      variantNonce: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      stream: 'shuffle',
    ).shuffle(first);
    LeaderboardRandom.derive(
      questionSeed: 7,
      stationContinent: 'EU',
      variantNonce: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      stream: 'shuffle',
    ).shuffle(second);
    expect(first, second);
    expect(first.toSet(), hasLength(20));
  });
}
