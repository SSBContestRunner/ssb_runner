import 'dart:typed_data';

/// Peaks and total duration derived from one synthesized PCM buffer.
class PcmWaveform {
  const new({
    required this.peaks,
    required this.duration,
    required this.format,
  });

  factory fromPcm(
    Uint8List pcm, {
    int bars = 80,
    int sampleRate = 24000,
    int bytesPerSample = 2,
  }) {
    final bytes = bytesPerSample <= 0 ? 2 : bytesPerSample;
    final totalSamples = pcm.length ~/ bytes;
    if (totalSamples <= 0 || bars <= 0) {
      return PcmWaveform(
        peaks: const <double>[],
        duration: Duration.zero,
        format: (
          sampleRate: sampleRate,
          bytesPerSample: bytes,
          totalSamples: 0,
        ),
      );
    }
    final peaks = List<double>.filled(bars, 0);
    for (var bar = 0; bar < bars; bar++) {
      final start = bar * totalSamples ~/ bars;
      final end = ((bar + 1) * totalSamples ~/ bars).clamp(
        start + 1,
        totalSamples,
      );
      var peak = 0.0;
      for (var sample = start; sample < end; sample++) {
        final offset = sample * bytes;
        final value = _sampleAt(pcm, offset, bytes);
        final magnitude = value.abs() / 32768.0;
        if (magnitude > peak) peak = magnitude;
      }
      peaks[bar] = peak.clamp(0.0, 1.0);
    }
    final micros = totalSamples * 1000000 ~/ sampleRate;
    return PcmWaveform(
      peaks: peaks,
      duration: Duration(microseconds: micros),
      format: (
        sampleRate: sampleRate,
        bytesPerSample: bytes,
        totalSamples: totalSamples,
      ),
    );
  }

  final List<double> peaks;
  final Duration duration;
  final ({int sampleRate, int bytesPerSample, int totalSamples}) format;

  int get sampleRate => format.sampleRate;
  int get bytesPerSample => format.bytesPerSample;
  int get totalSamples => format.totalSamples;

  double progressAt(Duration position) {
    final total = duration.inMicroseconds;
    if (total <= 0) return 0;
    return (position.inMicroseconds / total).clamp(0.0, 1.0);
  }
}

double _sampleAt(Uint8List pcm, int offset, int bytes) {
  if (bytes == 1) {
    return (pcm[offset] - 128).toDouble();
  }
  if (offset + 1 >= pcm.length) return 0;
  final raw = pcm[offset] | (pcm[offset + 1] << 8);
  return (raw >= 0x8000 ? raw - 0x10000 : raw).toDouble();
}
