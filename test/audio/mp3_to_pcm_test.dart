import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/mp3_to_pcm.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decodes a voice MP3 to 24 kHz mono 16-bit PCM', () async {
    final mp3 = Uint8List.sublistView(
      await rootBundle.load('assets/voice/Global/Common/CQ.mp3'),
    );
    final pcm = await mp3ToPcm(mp3);

    expect(pcm, isNotEmpty);
    // The source is 1.212875 s at 24 kHz mono: 29,109 frames / 58,218 bytes.
    // Browser decoders may trim encoder padding slightly differently from the
    // pure Dart decoder, so allow a few milliseconds.
    expect(pcm.length, closeTo(58218, 2000));

    final data = ByteData.sublistView(pcm);
    var peak = 0;
    for (var offset = 0; offset + 1 < pcm.length; offset += 2) {
      final sample = data.getInt16(offset, Endian.little).abs();
      if (sample > peak) {
        peak = sample;
      }
    }
    expect(peak, greaterThan(1000), reason: 'decoded clip must not be silent');
  });
}
