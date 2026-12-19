import 'dart:typed_data';

const List<int> _bitratesMpeg1Layer3 = <int>[
  0,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  160,
  192,
  224,
  256,
  320,
  0,
];

const List<int> _bitratesMpeg2Layer3 = <int>[
  0,
  8,
  16,
  24,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
  0,
];

const List<int> _sampleRatesMpeg1 = <int>[44100, 48000, 32000];
const List<int> _sampleRatesMpeg2 = <int>[22050, 24000, 16000];
const List<int> _sampleRatesMpeg25 = <int>[11025, 12000, 8000];

/// Deterministic MP3 frame summary parsed purely from file bytes.
class Mp3Info {
  const new({
    required this.frameCount,
    required this.sampleRate,
    required this.bitrateKbps,
    required this.durationUs,
  });

  final int frameCount;

  /// Sample rate in Hz when every frame shares one rate, otherwise 0.
  final int sampleRate;

  /// Constant bitrate in kbps when every frame shares one rate, otherwise 0.
  final int bitrateKbps;

  /// Lower-bound duration in integer microseconds.
  final int durationUs;

  /// Lower-bound duration in integer milliseconds.
  int get durationMs => durationUs ~/ 1000;

  bool get isConstantBitrate => bitrateKbps > 0;
}

/// Parses an MP3 clip's MPEG Layer III frames without decoding audio.
///
/// The voice pack consists of CBR Layer III clips with an optional ID3v2
/// header and an optional ID3v1 trailer. For each frame the exact byte length
/// and sample count are derived from the frame header; the duration is the sum
/// of `samples / sampleRate` accumulated with integer floor division so the
/// result is deterministic and never overestimates the clip length.
Mp3Info parseMp3(Uint8List bytes) {
  var offset = _skipId3v2(bytes);
  var frameCount = 0;
  var firstSampleRate = 0;
  var firstBitrate = 0;
  var mixedSampleRate = false;
  var mixedBitrate = false;
  final samplesByRate = <int, int>{};
  while (offset + 4 <= bytes.length) {
    if (_isId3v1Trailer(bytes, offset)) {
      offset = bytes.length;
      break;
    }
    final header = _readFrameHeader(bytes, offset, bytes.length);
    firstSampleRate = frameCount == 0 ? header.sampleRate : firstSampleRate;
    firstBitrate = frameCount == 0 ? header.bitrateKbps : firstBitrate;
    if (header.sampleRate != firstSampleRate) {
      mixedSampleRate = true;
    }
    if (header.bitrateKbps != firstBitrate) {
      mixedBitrate = true;
    }
    samplesByRate[header.sampleRate] =
        (samplesByRate[header.sampleRate] ?? 0) + header.samples;
    offset += header.frameLength;
    frameCount++;
  }
  if (frameCount == 0) {
    throw const FormatException('MP3 contains no Layer III frames');
  }
  if (offset != bytes.length) {
    throw FormatException(
      'MP3 has ${bytes.length - offset} trailing bytes after the last frame',
    );
  }
  var durationUs = 0;
  final rates = samplesByRate.keys.toList()..sort();
  for (final rate in rates) {
    final samples = samplesByRate[rate]!;
    durationUs += samples * 1000000 ~/ rate;
  }
  return Mp3Info(
    frameCount: frameCount,
    sampleRate: mixedSampleRate ? 0 : firstSampleRate,
    bitrateKbps: mixedBitrate ? 0 : firstBitrate,
    durationUs: durationUs,
  );
}

int _skipId3v2(Uint8List bytes) {
  if (bytes.length < 10 ||
      bytes[0] != 0x49 ||
      bytes[1] != 0x44 ||
      bytes[2] != 0x33) {
    return 0;
  }
  final flags = bytes[5];
  final size =
      ((bytes[6] & 0x7F) << 21) |
      ((bytes[7] & 0x7F) << 14) |
      ((bytes[8] & 0x7F) << 7) |
      (bytes[9] & 0x7F);
  final footer = (flags & 0x10) != 0 ? 10 : 0;
  final offset = 10 + size + footer;
  if (offset > bytes.length) {
    throw const FormatException('MP3 ID3v2 header exceeds the file size');
  }
  return offset;
}

bool _isId3v1Trailer(Uint8List bytes, int offset) {
  final remaining = bytes.length - offset;
  if (remaining == 128 &&
      bytes[offset] == 0x54 &&
      bytes[offset + 1] == 0x41 &&
      bytes[offset + 2] == 0x47) {
    return true;
  }
  return false;
}

({int frameLength, int samples, int sampleRate, int bitrateKbps})
_readFrameHeader(Uint8List bytes, int offset, int length) {
  final b0 = bytes[offset];
  final b1 = bytes[offset + 1];
  final b2 = bytes[offset + 2];
  if (b0 != 0xFF || (b1 & 0xE0) != 0xE0) {
    throw FormatException('MP3 frame sync missing at byte offset $offset');
  }
  final versionBits = (b1 >> 3) & 0x03;
  final layerBits = (b1 >> 1) & 0x03;
  if (layerBits != 0x01) {
    throw FormatException(
      'Unsupported MPEG layer bits $layerBits at byte offset $offset',
    );
  }
  final bitrateIndex = (b2 >> 4) & 0x0F;
  final sampleRateIndex = (b2 >> 2) & 0x03;
  final padding = (b2 >> 1) & 0x01;
  if (bitrateIndex == 0 || bitrateIndex == 0x0F || sampleRateIndex == 3) {
    throw FormatException('Invalid MP3 frame header at byte offset $offset');
  }
  final int bitrateKbps;
  final int sampleRate;
  final int samples;
  final int frameLength;
  switch (versionBits) {
    case 0x03:
      bitrateKbps = _bitratesMpeg1Layer3[bitrateIndex];
      sampleRate = _sampleRatesMpeg1[sampleRateIndex];
      samples = 1152;
      frameLength = 144000 * bitrateKbps ~/ sampleRate + padding;
    case 0x02:
      bitrateKbps = _bitratesMpeg2Layer3[bitrateIndex];
      sampleRate = _sampleRatesMpeg2[sampleRateIndex];
      samples = 576;
      frameLength = 72000 * bitrateKbps ~/ sampleRate + padding;
    case 0x00:
      bitrateKbps = _bitratesMpeg2Layer3[bitrateIndex];
      sampleRate = _sampleRatesMpeg25[sampleRateIndex];
      samples = 576;
      frameLength = 72000 * bitrateKbps ~/ sampleRate + padding;
    default:
      throw FormatException(
        'Reserved MPEG version bits at byte offset $offset',
      );
  }
  if (frameLength <= 4 || offset + frameLength > length) {
    throw FormatException('Truncated MP3 frame at byte offset $offset');
  }
  return (
    frameLength: frameLength,
    samples: samples,
    sampleRate: sampleRate,
    bitrateKbps: bitrateKbps,
  );
}
