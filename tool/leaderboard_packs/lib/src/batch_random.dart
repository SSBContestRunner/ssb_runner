import 'dart:math';

/// Injectable randomness for the offline batch pipeline.
///
/// Production uses `Random.secure()`; tests inject fixed values so candidate
/// seeds, 128-bit variant nonces and `pick_rank` values are deterministic.
abstract class BatchRandomSource {
  /// CSPRNG candidate question seed in `[0, 2^53)`.
  int nextQuestionSeed();

  /// Independent 128-bit CSPRNG variant nonce, 32 lower-case hex characters.
  String nextVariantNonce();

  /// CSPRNG 32-bit draw used for `pick_rank` and other batch metadata.
  int nextUint32();
}

/// Production CSPRNG source backed by `Random.secure()`.
class SecureBatchRandomSource implements BatchRandomSource {
  new([Random? random]) : _random = random ?? Random.secure();

  final Random _random;

  @override
  int nextQuestionSeed() {
    final high = _random.nextInt(1 << 26);
    final low = _random.nextInt(1 << 26);
    return (high << 26) | low;
  }

  @override
  String nextVariantNonce() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  @override
  int nextUint32() {
    final high = _random.nextInt(1 << 16);
    final low = _random.nextInt(1 << 16);
    return (high << 16) | low;
  }
}

/// Wraps another source and records every draw in order so a batch can be
/// replayed exactly with [ScriptedBatchRandomSource].
class RecordingBatchRandomSource implements BatchRandomSource {
  new(this.inner);

  final BatchRandomSource inner;
  final List<int> questionSeeds = <int>[];
  final List<String> variantNonces = <String>[];
  final List<int> uint32Values = <int>[];

  @override
  int nextQuestionSeed() {
    final value = inner.nextQuestionSeed();
    questionSeeds.add(value);
    return value;
  }

  @override
  String nextVariantNonce() {
    final value = inner.nextVariantNonce();
    variantNonces.add(value);
    return value;
  }

  @override
  int nextUint32() {
    final value = inner.nextUint32();
    uint32Values.add(value);
    return value;
  }

  Map<String, Object?> toSeedPlanJson() => <String, Object?>{
    'format': 'lb.seed_plan.v1',
    'questionSeeds': questionSeeds,
    'variantNonces': variantNonces,
    'uint32Values': uint32Values,
  };
}

/// Scripted source for tests and deterministic replay.
class ScriptedBatchRandomSource implements BatchRandomSource {
  new({
    List<int>? questionSeeds,
    List<String>? variantNonces,
    List<int>? uint32Values,
  }) : _seeds = List<int>.of(questionSeeds ?? const <int>[]),
       _nonces = List<String>.of(variantNonces ?? const <String>[]),
       _uint32s = List<int>.of(uint32Values ?? const <int>[]);

  final List<int> _seeds;
  final List<String> _nonces;
  final List<int> _uint32s;
  int _seedIndex = 0;
  int _nonceIndex = 0;
  int _uint32Index = 0;

  @override
  int nextQuestionSeed() {
    if (_seedIndex >= _seeds.length) {
      throw StateError('ScriptedBatchRandomSource ran out of question seeds');
    }
    return _seeds[_seedIndex++];
  }

  @override
  String nextVariantNonce() {
    if (_nonceIndex >= _nonces.length) {
      throw StateError('ScriptedBatchRandomSource ran out of variant nonces');
    }
    return _nonces[_nonceIndex++];
  }

  @override
  int nextUint32() {
    if (_uint32Index >= _uint32s.length) {
      throw StateError('ScriptedBatchRandomSource ran out of uint32 values');
    }
    return _uint32s[_uint32Index++];
  }
}
