import 'dart:math';

/// The single random source for a training session.
///
/// The seed is split into independent sub-streams per domain, so drawing one
/// extra callsign cannot shift the exchange, phonic or audio sequences (Dart's
/// [Random] is sequence-coupled). This is what makes `questionSeed` and
/// `audioSeed` independently reproducible (design §5.2).
class SessionRandom {
  factory(int seed) => SessionRandom._(
    Random(_derive(seed, 'callsign')),
    Random(_derive(seed, 'exchange')),
    Random(_derive(seed, 'phonic')),
    Random(_derive(seed, 'audio')),
    seed,
  );
  new _(this._callsign, this._exchange, this._phonic, this._audio, this.seed);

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
  static List<int> pileupGapsMs({
    required int audioSeed,
    required String difficultyId,
    required int roundGeneration,
    required List<String> callsigns,
    required int minGapMs,
    required int maxGapMs,
  }) {
    final gapCount = callsigns.length - 1;
    if (gapCount <= 0) {
      return const <int>[];
    }

    final tag =
        'pileup-delay-v1|$difficultyId|$roundGeneration|'
        '${callsigns.join(',')}';
    var state = _derive(audioSeed, tag);
    const modulus = 2147483647;
    if (state == modulus) {
      state = 1;
    }
    final width = maxGapMs - minGapMs + 1;
    final gaps = <int>[];
    for (var index = 0; index < gapCount; index++) {
      state = (state * 48271) % modulus;
      gaps.add(minGapMs + state % width);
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
