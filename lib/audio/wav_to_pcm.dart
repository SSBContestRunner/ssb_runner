import 'dart:typed_data';

/// Extracts the raw PCM payload from a RIFF/WAVE buffer without dispatching to
/// a worker isolate; header scanning is sub-millisecond in-memory work.
Future<Uint8List> wavToPcm(Uint8List wav) async => _wavToPcm(wav);

Uint8List _wavToPcm(Uint8List wavData) {
  if (wavData.lengthInBytes < 44) {
    throw const FormatException("Invalid WAV: File too small");
  }

  final byteData = ByteData.sublistView(wavData);
  int offset = 0;

  if (String.fromCharCodes(wavData.sublist(0, 4)) != "RIFF") {
    throw const FormatException("Invalid WAV: Missing RIFF header");
  }

  if (String.fromCharCodes(wavData.sublist(8, 12)) != "WAVE") {
    throw const FormatException("Invalid WAV: Missing WAVE header");
  }

  offset = 12;

  while (offset + 8 <= wavData.length) {
    final chunkId = String.fromCharCodes(wavData.sublist(offset, offset + 4));
    final chunkSize = byteData.getUint32(offset + 4, Endian.little);

    if (chunkId == "data") {
      final dataStart = offset + 8;
      final dataEnd = dataStart + chunkSize;

      if (dataEnd > wavData.length) {
        throw const FormatException("Invalid WAV: Corrupted data chunk");
      }

      return wavData.sublist(dataStart, dataEnd);
    }

    offset += 8 + chunkSize;
  }

  throw const FormatException("PCM data not found in WAV");
}
