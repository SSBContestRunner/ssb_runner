part of 'ssb_baseband_sim.dart';

// ---------------------------------------------------------------------------
// Render budget (time-sliced cooperative yielding)
// ---------------------------------------------------------------------------

/// Wall-clock budget of one cooperatively yielding render slice.
class _RenderBudget {
  new({required this.watch, required this.limit, this.isAudioActive});

  final Stopwatch watch;
  final Duration limit;
  final bool Function()? isAudioActive;

  /// True once the current slice used up its share of main-thread time.
  bool get expired => watch.elapsed >= limit;

  /// Yields and restarts the budget. While a voice is playing the event loop is
  /// given a real gap so the audio callback gets a scheduling slot even on the
  /// single-threaded SoLoud backend.
  Future<void> yieldIfExpired() async {
    if (!expired) return;
    watch.stop();
    final busy = isAudioActive?.call() ?? false;
    await Future<void>.delayed(
      busy ? const Duration(milliseconds: 12) : Duration.zero,
    );
    watch
      ..reset()
      ..start();
  }
}

// ---------------------------------------------------------------------------
// Optional Audio AGC (mirrors ssb_noise_sim.py AGC)
// ---------------------------------------------------------------------------

class _SimpleAgc {
  new({required this.fs, double targetDb = -18.0, double maxGainDb = 30.0})
    : _target = _db2lin(targetDb),
      _maxGain = _db2lin(maxGainDb);

  static const double _attack = 0.005;
  static const double _release = 0.30;

  final int fs;
  final double _target;
  final double _maxGain;

  double _env = 1e-4;
  double _gain = 1;

  void processInPlace(Float64List buf, int n) {
    final dt = n / fs;
    var sumSq = 0.0;
    for (var i = 0; i < n; i++) {
      sumSq += buf[i] * buf[i];
    }
    final r = math.sqrt(sumSq / n + 1e-20);
    final tau = r > _env ? _attack : _release;
    final a = 1.0 - math.exp(-dt / tau);
    _env += (r - _env) * a;
    final g = (_target / (_env + 1e-9)).clamp(1.0 / _maxGain, _maxGain);
    _gain += (g - _gain) * 0.25;

    var peak = 0.0;
    for (var i = 0; i < n; i++) {
      final v = buf[i] * _gain;
      buf[i] = v;
      final mag = v.abs();
      if (mag > peak) peak = mag;
    }
    if (peak > 0.98) {
      for (var i = 0; i < n; i++) {
        buf[i] = _tanh(buf[i]);
      }
    }
  }
}

double _tanh(double x) {
  if (x > 10) return 1;
  if (x < -10) return -1;
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}

// ---------------------------------------------------------------------------
// Seam crossfade and PCM16 conversion
// ---------------------------------------------------------------------------

/// Equal-power seam crossfade over the final [fadeSamples].
Float64List _crossfadeSeam(Float64List raw, int loopSamples, int fadeSamples) {
  final loop = Float64List(loopSamples);
  for (var i = 0; i < loopSamples; i++) {
    if (i < fadeSamples) {
      final theta = (math.pi / 2.0) * i / fadeSamples;
      loop[i] =
          raw[i] * math.sin(theta) + raw[loopSamples + i] * math.cos(theta);
    } else {
      loop[i] = raw[i];
    }
  }
  return loop;
}

/// Time-budgeted, byte-identical variant of [_crossfadeSeam].
Future<Float64List> _crossfadeSeamAsync(
  Float64List raw,
  int loopSamples,
  int fadeSamples,
  _RenderBudget budget,
) async {
  const chunk = 2048;
  final loop = Float64List(loopSamples);
  for (var start = 0; start < loopSamples; start += chunk) {
    final end = math.min(loopSamples, start + chunk);
    for (var i = start; i < end; i++) {
      if (i < fadeSamples) {
        final theta = (math.pi / 2.0) * i / fadeSamples;
        loop[i] =
            raw[i] * math.sin(theta) + raw[loopSamples + i] * math.cos(theta);
      } else {
        loop[i] = raw[i];
      }
    }
    await budget.yieldIfExpired();
  }
  return loop;
}

/// Converts [loopSamples] full-scale floats into little-endian PCM16 bytes.
Uint8List _toPcm16(Float64List loop, int loopSamples) {
  final bytes = Uint8List(loopSamples * 2);
  final out = ByteData.sublistView(bytes);
  for (var i = 0; i < loopSamples; i++) {
    final v = loop[i].clamp(-1.0, 1.0);
    out.setInt16(
      i * 2,
      (v * 32767.0).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return bytes;
}

/// Time-budgeted, byte-identical variant of [_toPcm16].
Future<Uint8List> _toPcm16Async(
  Float64List loop,
  int loopSamples,
  _RenderBudget budget,
) async {
  const chunk = 2048;
  final bytes = Uint8List(loopSamples * 2);
  final out = ByteData.sublistView(bytes);
  for (var start = 0; start < loopSamples; start += chunk) {
    final end = math.min(loopSamples, start + chunk);
    for (var i = start; i < end; i++) {
      final v = loop[i].clamp(-1.0, 1.0);
      out.setInt16(
        i * 2,
        (v * 32767.0).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    await budget.yieldIfExpired();
  }
  return bytes;
}

// ---------------------------------------------------------------------------
// Look-ahead peak limiter
// ---------------------------------------------------------------------------

/// Smooth look-ahead peak limiter used by the loop renderer.
///
/// Only peaks above [ceiling] are attenuated, and the gain reduction is derived
/// from the minimum gain needed over the next few milliseconds, so it starts
/// before the peak instead of clipping it.
void _limitPeaksLookAhead(Float64List samples, double ceiling, int sampleRate) {
  final desiredGain = _desiredGains(samples, ceiling);
  if (desiredGain == null) return;
  final lookAhead = math.max(1, sampleRate * 5 ~/ 1000);
  final windowGain = _windowMinimum(desiredGain, lookAhead);
  _applyGain(samples, windowGain, math.exp(-1.0 / (0.06 * sampleRate)));
}

/// Time-budgeted, byte-identical variant of [_limitPeaksLookAhead].
Future<void> _limitPeaksLookAheadAsync(
  Float64List samples,
  double ceiling,
  int sampleRate,
  _RenderBudget budget,
) async {
  final desiredGain = await _desiredGainsAsync(samples, ceiling, budget);
  if (desiredGain == null) return;
  final lookAhead = math.max(1, sampleRate * 5 ~/ 1000);
  final windowGain = await _windowMinimumAsync(desiredGain, lookAhead, budget);
  await _applyGainAsync(
    samples,
    windowGain,
    math.exp(-1.0 / (0.06 * sampleRate)),
    budget,
  );
}

/// Required gain per sample, or null when nothing has to be limited.
Float64List? _desiredGains(Float64List samples, double ceiling) {
  final count = samples.length;
  final desiredGain = Float64List(count);
  var needsLimiting = false;
  for (var i = 0; i < count; i++) {
    final mag = samples[i].abs();
    if (mag > ceiling) {
      desiredGain[i] = ceiling / mag;
      needsLimiting = true;
    } else {
      desiredGain[i] = 1.0;
    }
  }
  return needsLimiting ? desiredGain : null;
}

Future<Float64List?> _desiredGainsAsync(
  Float64List samples,
  double ceiling,
  _RenderBudget budget,
) async {
  const chunk = 16384;
  final count = samples.length;
  final desiredGain = Float64List(count);
  var needsLimiting = false;
  for (var start = 0; start < count; start += chunk) {
    final end = math.min(count, start + chunk);
    for (var i = start; i < end; i++) {
      final mag = samples[i].abs();
      if (mag > ceiling) {
        desiredGain[i] = ceiling / mag;
        needsLimiting = true;
      } else {
        desiredGain[i] = 1.0;
      }
    }
    await budget.yieldIfExpired();
  }
  return needsLimiting ? desiredGain : null;
}

/// Sliding-window minimum of [desiredGain] over `[i, i + lookAhead]`.
Float64List _windowMinimum(Float64List desiredGain, int lookAhead) {
  final count = desiredGain.length;
  final windowGain = Float64List(count);
  final deque = Int32List(count);
  var head = 0;
  var tail = 0;
  for (var i = count - 1; i >= 0; i--) {
    while (head < tail && deque[head] > i + lookAhead) {
      head++;
    }
    final gain = desiredGain[i];
    while (tail > head && desiredGain[deque[tail - 1]] >= gain) {
      tail--;
    }
    deque[tail++] = i;
    windowGain[i] = desiredGain[deque[head]];
  }
  return windowGain;
}

/// Time-budgeted, byte-identical variant of [_windowMinimum].
Future<Float64List> _windowMinimumAsync(
  Float64List desiredGain,
  int lookAhead,
  _RenderBudget budget,
) async {
  const chunk = 16384;
  final count = desiredGain.length;
  final windowGain = Float64List(count);
  final deque = Int32List(count);
  var head = 0;
  var tail = 0;
  for (var i = count - 1; i >= 0; i--) {
    while (head < tail && deque[head] > i + lookAhead) {
      head++;
    }
    final gain = desiredGain[i];
    while (tail > head && desiredGain[deque[tail - 1]] >= gain) {
      tail--;
    }
    deque[tail++] = i;
    windowGain[i] = desiredGain[deque[head]];
    if ((count - i) % chunk == 0) {
      await budget.yieldIfExpired();
    }
  }
  return windowGain;
}

/// Applies [windowGain] with instant attack and smooth release.
void _applyGain(Float64List samples, Float64List windowGain, double release) {
  var gain = 1.0;
  for (var i = 0; i < samples.length; i++) {
    final target = windowGain[i];
    if (target < gain) {
      gain = target;
    } else {
      gain = target + (gain - target) * release;
    }
    samples[i] *= gain;
  }
}

/// Time-budgeted, byte-identical variant of [_applyGain].
Future<void> _applyGainAsync(
  Float64List samples,
  Float64List windowGain,
  double release,
  _RenderBudget budget,
) async {
  const chunk = 16384;
  var gain = 1.0;
  final count = samples.length;
  for (var start = 0; start < count; start += chunk) {
    final end = math.min(count, start + chunk);
    for (var i = start; i < end; i++) {
      final target = windowGain[i];
      if (target < gain) {
        gain = target;
      } else {
        gain = target + (gain - target) * release;
      }
      samples[i] *= gain;
    }
    await budget.yieldIfExpired();
  }
}
