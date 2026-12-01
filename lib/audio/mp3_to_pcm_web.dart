import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Decodes a voice MP3 with the browser's audio decoder.
///
/// An `OfflineAudioContext` at 24 kHz makes `decodeAudioData` resample the
/// 32 kHz clip while decoding, so the result already matches the mixer's fixed
/// sample rate. This is native-speed and does not block on the pure Dart codec.
Future<Uint8List> mp3ToPcm(Uint8List mp3) async {
  final audioBuffer = await _context
      .decodeAudioData(Uint8List.fromList(mp3).buffer.toJS)
      .toDart;

  final channels = audioBuffer.numberOfChannels;
  final left = audioBuffer.getChannelData(0).toDart;
  final right = channels > 1 ? audioBuffer.getChannelData(1).toDart : null;

  final bytes = Uint8List(left.length * 2);
  final data = ByteData.sublistView(bytes);
  for (var frame = 0; frame < left.length; frame++) {
    var value = left[frame];
    if (right != null) {
      value = (value + right[frame]) / 2;
    }
    value = value.clamp(-1.0, 1.0);
    data.setInt16(frame * 2, (value * 32767).round(), Endian.little);
  }
  return bytes;
}

web.OfflineAudioContext? _decoder;

/// One context is enough for every clip; creating one per file would allocate
/// an audio graph (and its thread) hundreds of times during a session.
web.OfflineAudioContext get _context =>
    _decoder ??= web.OfflineAudioContext(1.toJS, 1, 24000);
