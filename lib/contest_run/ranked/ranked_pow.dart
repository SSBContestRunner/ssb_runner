import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Default upper bound on PoW hash attempts before [solveRankedPow] gives up.
///
/// Difficulty is a server policy knob; the ceiling only stops a client from
/// spinning forever on a corrupted challenge.
const int kDefaultPowMaxAttempts = 1 << 24;

/// Largest legal `difficultyBits` for SHA-256.
const int kMaxPowDifficultyBits = 256;

const String _powSeparator = ':';

/// Machine reasons a proof-of-work request cannot be solved or verified.
enum RankedPowError {
  invalidChallenge,
  invalidDifficulty,
  invalidNonce,
  exhausted,
}

/// Typed failure thrown by [solveRankedPow] and [verifyRankedPow].
class RankedPowException implements Exception {
  const new(this.error, [this.message = '']);

  final RankedPowError error;
  final String message;

  @override
  String toString() =>
      'RankedPowException(${error.name}${message.isEmpty ? '' : ': $message'})';
}

/// Successful proof-of-work solution: decimal [nonce] and hash [attempts].
class RankedPowSolution {
  const new({required this.nonce, required this.attempts});

  /// Canonical decimal counter sent as `powNonce`.
  final String nonce;

  /// Number of hashes computed, starting at 1 for counter `0`.
  final int attempts;
}

/// Finds the smallest decimal `counter` such that
/// `sha256(utf8(challenge + ":" + counter))` has at least [difficultyBits]
/// leading zero bits.
///
/// The search starts at `0`, uses the decimal representation without padding
/// and is deterministic. Throws [RankedPowException] for malformed input or
/// when `maxAttempts` is exhausted; solutions are never logged.
RankedPowSolution solveRankedPow({
  required String challenge,
  required int difficultyBits,
  int maxAttempts = kDefaultPowMaxAttempts,
}) {
  _validateChallenge(challenge);
  _validateDifficulty(difficultyBits);
  if (maxAttempts <= 0) {
    throw const RankedPowException(
      RankedPowError.invalidDifficulty,
      'maxAttempts must be positive',
    );
  }
  final prefix = utf8.encode('$challenge$_powSeparator');
  for (var counter = 0; counter < maxAttempts; counter++) {
    if (_matches(prefix, counter, difficultyBits)) {
      return RankedPowSolution(
        nonce: counter.toString(),
        attempts: counter + 1,
      );
    }
  }
  throw RankedPowException(
    RankedPowError.exhausted,
    'no solution within $maxAttempts attempts',
  );
}

/// Checks that [nonce] solves [challenge] at [difficultyBits].
///
/// Returns `false` when the nonce does not satisfy the difficulty; throws
/// [RankedPowException] for a malformed challenge, difficulty or nonce.
bool verifyRankedPow({
  required String challenge,
  required String nonce,
  required int difficultyBits,
}) {
  _validateChallenge(challenge);
  _validateDifficulty(difficultyBits);
  if (!RegExp(r'^[0-9]{1,19}$').hasMatch(nonce)) {
    throw const RankedPowException(
      RankedPowError.invalidNonce,
      'nonce must be a canonical decimal counter',
    );
  }
  final prefix = utf8.encode('$challenge$_powSeparator');
  final digits = ascii.encode(nonce);
  final digest = sha256.convert(<int>[...prefix, ...digits]).bytes;
  return _leadingZeroBits(digest) >= difficultyBits;
}

bool _matches(List<int> prefix, int counter, int difficultyBits) {
  final digits = ascii.encode(counter.toString());
  final input = Uint8List(prefix.length + digits.length)
    ..setRange(0, prefix.length, prefix)
    ..setRange(prefix.length, prefix.length + digits.length, digits);
  final digest = sha256.convert(input).bytes;
  return _leadingZeroBits(digest) >= difficultyBits;
}

int _leadingZeroBits(List<int> digest) {
  var bits = 0;
  for (final byte in digest) {
    if (byte != 0) {
      return bits + _byteLeadingZeros(byte);
    }
    bits += 8;
  }
  return bits;
}

int _byteLeadingZeros(int byte) {
  var zeros = 0;
  var value = byte;
  while ((value & 0x80) == 0) {
    zeros++;
    value = (value << 1) & 0xff;
  }
  return zeros;
}

void _validateChallenge(String challenge) {
  if (challenge.isEmpty || challenge.length > 4096) {
    throw const RankedPowException(
      RankedPowError.invalidChallenge,
      'challenge must be 1..4096 characters',
    );
  }
  for (final rune in challenge.runes) {
    if (rune <= 0x20 || rune == 0x7f) {
      throw const RankedPowException(
        RankedPowError.invalidChallenge,
        'challenge must not contain whitespace or control characters',
      );
    }
  }
}

void _validateDifficulty(int difficultyBits) {
  if (difficultyBits < 0 || difficultyBits > kMaxPowDifficultyBits) {
    throw const RankedPowException(
      RankedPowError.invalidDifficulty,
      'difficultyBits must be within 0..256',
    );
  }
}
