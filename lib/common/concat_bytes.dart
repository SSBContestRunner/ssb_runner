import 'dart:typed_data';

/// Concatenates PCM buffers synchronously on the caller isolate; copying tens
/// to hundreds of kilobytes takes well under a millisecond and avoids a
/// cross-isolate round-trip.
Future<Uint8List> concatUint8List(List<Uint8List> lists) async =>
    concatUint8ListSync(lists);

Uint8List concatUint8ListSync(List<Uint8List> lists) {
  final bytesBuilder = BytesBuilder(copy: false);

  for (final bytes in lists) {
    bytesBuilder.add(bytes);
  }
  return bytesBuilder.toBytes();
}
