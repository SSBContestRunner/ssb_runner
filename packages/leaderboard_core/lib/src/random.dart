import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const int _mask32 = 0xFFFFFFFF;
const int _twoPow32 = 0x100000000;
const int _maxQuestionSeed = 9007199254740991; // 2^53 - 1
final RegExp _decimalSeed = RegExp(r'^[0-9]+$');

/// Frozen deterministic PRNG for every reproducible leaderboard path.
///
/// Algorithm: **xoshiro128\*\*** over four 32-bit lanes, seeded by the first
/// 16 bytes of `SHA-256(domain)` interpreted as four big-endian uint32 values
/// (an all-zero state is replaced by `0x9E3779B9` in lane 0).
///
/// The generator and scoring paths use this class instead of `dart:math
/// Random`. All 32-bit multiplication is implemented with 16-bit limbs so the
/// results are identical on the Dart VM and on JavaScript/Web, where numbers
/// are IEEE-754 doubles.
///
/// `LeaderboardRandom.derive` freezes the domain string
/// `"lb:v1:prng|<questionSeed>|<stationContinent>|<variantNonce>|<stream>"`.
/// Callers use distinct stream labels (for example one stream per continent
/// pool, one for placement and one for exchanges) so that changing the draw
/// count of one domain never shifts another domain.
class LeaderboardRandom {
  new _(this._s0, this._s1, this._s2, this._s3);

  /// Builds a deterministic stream from an explicit domain string.
  factory fromDomain(String domain) {
    final digest = sha256.convert(utf8.encode(domain)).bytes;
    return LeaderboardRandom.fromSeedBytes(digest);
  }

  /// Builds a deterministic stream from `(questionSeed, stationContinent,
  /// variantNonce, stream)` using the frozen `lb:v1:prng|...` domain.
  factory derive({
    required Object questionSeed,
    required String stationContinent,
    required String variantNonce,
    required String stream,
  }) {
    final seed = formatQuestionSeed(questionSeed);
    return LeaderboardRandom.fromDomain(
      'lb:v1:prng|$seed|$stationContinent|$variantNonce|$stream',
    );
  }

  /// Seeds the four lanes from the first 16 bytes of [seedBytes].
  factory fromSeedBytes(List<int> seedBytes) {
    if (seedBytes.length < 16) {
      throw ArgumentError.value(
        seedBytes.length,
        'seedBytes',
        'at least 16 bytes are required',
      );
    }
    final data = ByteData.sublistView(Uint8List.fromList(seedBytes), 0, 16);
    var s0 = data.getUint32(0);
    final s1 = data.getUint32(4);
    final s2 = data.getUint32(8);
    final s3 = data.getUint32(12);
    if (s0 == 0 && s1 == 0 && s2 == 0 && s3 == 0) {
      s0 = 0x9E3779B9;
    }
    return LeaderboardRandom._(s0, s1, s2, s3);
  }

  /// Fixed 64-bit seed helper used by golden tests: pads or hashes the input
  /// into 16 bytes deterministically.
  factory fromState(int s0, int s1, int s2, int s3) {
    return LeaderboardRandom._(
      s0 & _mask32,
      s1 & _mask32,
      s2 & _mask32,
      s3 & _mask32,
    );
  }

  int _s0;
  int _s1;
  int _s2;
  int _s3;

  /// Next unsigned 32-bit value (`0 <= value <= 2^32 - 1`).
  int nextUint32() {
    final result = _mul32(_rotl(_mul32(_s1, 5), 7), 9);
    final t = (_s1 << 9) & _mask32;
    _s2 ^= _s0;
    _s3 ^= _s1;
    _s1 ^= _s2;
    _s0 ^= _s3;
    _s2 ^= t;
    _s3 = _rotl(_s3, 11);
    return result;
  }

  /// Uniform integer in `[0, max)`, using rejection sampling so the result is
  /// unbiased and identical on every runtime.
  int nextInt(int max) {
    if (max <= 0 || max > _twoPow32) {
      throw RangeError.range(max, 1, _twoPow32, 'max');
    }
    final limit = _twoPow32 - (_twoPow32 % max);
    while (true) {
      final value = nextUint32();
      if (value < limit) {
        return value % max;
      }
    }
  }

  /// Uniform double in `[0, 1)` with 32 bits of resolution.
  double nextUnit() => nextUint32() / _twoPow32;

  /// Alias for [nextUnit].
  double nextDouble() => nextUnit();

  /// Returns a uniform index in `[0, max)`; mirrors [nextInt].
  int nextIndex(int max) => nextInt(max);

  /// In-place Fisher-Yates shuffle driven by this stream.
  void shuffle<T>(List<T> values) {
    for (var i = values.length - 1; i > 0; i--) {
      final j = nextInt(i + 1);
      final temp = values[i];
      values[i] = values[j];
      values[j] = temp;
    }
  }
}

/// Canonical decimal string for a Protocol v1 `questionSeed`.
///
/// Accepts a non-negative `int` or decimal string below `2^53` and strips
/// insignificant leading zeros so `123`, `'123'` and `'0123'` share one
/// domain.
String formatQuestionSeed(Object seed) {
  final int value;
  if (seed is int) {
    value = seed;
  } else if (seed is String) {
    if (!_decimalSeed.hasMatch(seed)) {
      throw ArgumentError.value(seed, 'questionSeed', 'not a decimal string');
    }
    value = int.tryParse(seed) ?? -1;
    if (value < 0) {
      throw ArgumentError.value(seed, 'questionSeed', 'out of range');
    }
  } else {
    throw ArgumentError.value(
      seed,
      'questionSeed',
      'must be an int or a decimal string below 2^53',
    );
  }
  if (value < 0 || value > _maxQuestionSeed) {
    throw ArgumentError.value(seed, 'questionSeed', 'must be in [0, 2^53)');
  }
  return value.toString();
}

int _mul32(int a, int b) {
  final aLow = a & 0xFFFF;
  final aHigh = (a >> 16) & 0xFFFF;
  final bLow = b & 0xFFFF;
  final bHigh = (b >> 16) & 0xFFFF;
  final low = aLow * bLow;
  // Fits well below 2^53 even on JavaScript doubles.
  final cross = aLow * bHigh + aHigh * bLow;
  return (low + cross * 0x10000) & _mask32;
}

int _rotl(int value, int bits) =>
    ((value << bits) & _mask32) | (value >> (32 - bits));
