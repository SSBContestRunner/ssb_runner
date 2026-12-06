import 'dart:typed_data';

import 'package:glint_audio_pure/glint_audio_pure.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';

/// Decodes a voice MP3 to the 24 kHz mono 16-bit PCM the mixer expects.
///
/// The clips are encoded at 32 kHz because the pure Dart decoder only supports
/// MPEG-1 Layer III (32/44.1/48 kHz), while MPEG-2 24 kHz is not decoded
/// correctly. A short linear resample brings them back to the pipeline's fixed
/// 24 kHz rate.
Future<Uint8List> mp3ToPcm(Uint8List mp3) {
  return computePool.execute(() => _mp3ToPcm(mp3));
}

const int _targetSampleRate = 24000;

Uint8List _mp3ToPcm(Uint8List mp3) {
  final decoded = mp3Decode(mp3);
  if (decoded.samples.isEmpty ||
      decoded.channels <= 0 ||
      decoded.sampleRate <= 0) {
    throw const FormatException('Invalid MP3: no audio samples');
  }

  final channels = decoded.channels;
  final decodedFrames = decoded.samples.length ~/ channels;
  if (decodedFrames == 0) {
    throw const FormatException('Invalid MP3: no audio frames');
  }

  final ratio = decoded.sampleRate / _targetSampleRate;
  final outputFrames = (decodedFrames / ratio).floor();
  final pcm = Int16List(outputFrames);

  for (var frame = 0; frame < outputFrames; frame++) {
    final sourcePosition = frame * ratio;
    final first = sourcePosition.floor().clamp(0, decodedFrames - 1);
    final second = (first + 1).clamp(0, decodedFrames - 1);
    final fraction = sourcePosition - first;

    var sample = 0.0;
    for (var channel = 0; channel < channels; channel++) {
      final a = decoded.samples[first * channels + channel];
      final b = decoded.samples[second * channels + channel];
      sample += a + (b - a) * fraction;
    }
    sample /= channels;
    pcm[frame] = (sample.clamp(-1.0, 1.0) * 32767).round();
  }

  final bytes = Uint8List(pcm.length * 2);
  final data = ByteData.sublistView(bytes);
  for (var frame = 0; frame < pcm.length; frame++) {
    data.setInt16(frame * 2, pcm[frame], Endian.little);
  }
  return bytes;
}
