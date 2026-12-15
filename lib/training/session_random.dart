import 'dart:math';

/// Parameters for deriving reproducible pile-up inter-station gaps.
class PileupGapRequest {
  const new({
    required this.audioSeed,
    required this.difficultyId,
    required this.roundGeneration,
    required this.callsigns,
  });

  final int audioSeed;
  final String difficultyId;
  final int roundGeneration;
  final List<String> callsigns;
}

/// The single random source for a training session.
///
/// The seed is split into independent sub-streams per domain, so drawing one
/// extra callsign cannot shift the exchange, phonic or audio sequences (Dart's
/// [Random] is sequence-coupled). This is what makes `questionSeed` and
/// `audioSeed` independently reproducible (design §5.2).
class SessionRandom {
  new(this.seed)
    : _callsign = Random(_derive(seed, 'callsign')),
      _exchange = Random(_derive(seed, 'exchange')),
      _phonic = Random(_derive(seed, 'phonic')),
      _audio = Random(_derive(seed, 'audio'));

  final Random _callsign;
  final Random _exchange;
  final Random _phonic;
  final Random _audio;

  /// The seed this instance was derived from.
  final int seed;

  int nextCallsignIndex(int length) => _callsign.nextInt(length);

  /// Draws an exchange in `1..max` inclusive.
  int nextExchange(int max) => _exchange.nextInt(max) + 1;

  int nextPhonicType(int max) => _phonic.nextInt(max);

  double nextAudioUnit() => _audio.nextDouble();

  /// Derives the reproducible inter-station gaps for one pile-up playback.
  ///
  /// The result has `max(0, callsigns.length - 1)` entries in milliseconds,
  /// one per adjacent pair in playback order. It is stateless and does not
  /// consume any of the four session streams, so both a live mix and its
  /// pre-synthesis share the same schedule without perturbing question or
  /// audio sequences.
  static List<int> pileupGapsMs(
    PileupGapRequest request, {
    required ({int min, int max}) gapRangeMs,
  }) {
    final gapCount = request.callsigns.length - 1;
    if (gapCount <= 0) {
      return const <int>[];
    }

    final tag =
        'pileup-delay-v1|${request.difficultyId}|${request.roundGeneration}|'
        '${request.callsigns.join(',')}';
    var state = _derive(request.audioSeed, tag);
    const modulus = 2147483647;
    if (state == modulus) {
      state = 1;
    }
    final width = gapRangeMs.max - gapRangeMs.min + 1;
    final gaps = <int>[];
    for (var index = 0; index < gapCount; index++) {
      state = (state * 48271) % modulus;
      gaps.add(gapRangeMs.min + state % width);
    }
    return gaps;
  }

  /// Stable, allocation-free string mix so the derivation never depends on the
  /// runtime's hash seed.
  static int _derive(int seed, String tag) {
    var hash = seed & 0x7fffffff;
    for (final unit in tag.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }
}
