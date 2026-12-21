import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';
import 'package:ssb_runner/audio/wav_to_pcm.dart';

Uint8List _pcm(int samples) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(index * 2, index - samples ~/ 2, Endian.little);
  }
  return bytes;
}

String _ascii(Uint8List bytes, int offset) =>
    String.fromCharCodes(bytes.sublist(offset, offset + 4));

/// Builds a RIFF/WAVE file from explicit chunks, so the parser can be driven
/// through chunk layouts the writer never produces.
Uint8List _riff(List<({String id, List<int> body})> chunks) {
  final body = BytesBuilder();
  for (final chunk in chunks) {
    final header = ByteData(8)..setUint32(4, chunk.body.length, Endian.little);
    for (var index = 0; index < 4; index++) {
      header.setUint8(index, chunk.id.codeUnitAt(index));
    }
    body
      ..add(header.buffer.asUint8List())
      ..add(chunk.body);
  }
  final payload = body.toBytes();
  final file = Uint8List(12 + payload.length);
  ByteData.sublistView(file)
    ..setUint32(0, 0x52494646) // 'RIFF'
    ..setUint32(4, 4 + payload.length, Endian.little)
    ..setUint32(8, 0x57415645); // 'WAVE'
  file.setRange(12, file.length, payload);
  return file;
}

void main() {
  group('pcm16ToWav', () {
    test('writes a complete 44-byte mono RIFF/WAVE header', () {
      final pcm = _pcm(8);
      final wav = pcm16ToWav(pcm);

      expect(wav.length, 44 + pcm.length);
      final data = ByteData.sublistView(wav);
      expect(_ascii(wav, 0), 'RIFF');
      expect(data.getUint32(4, Endian.little), 36 + pcm.length);
      expect(_ascii(wav, 8), 'WAVE');
      expect(_ascii(wav, 12), 'fmt ');
      expect(data.getUint32(16, Endian.little), 16); // fmt chunk size
      expect(data.getUint16(20, Endian.little), 1); // PCM
      expect(data.getUint16(22, Endian.little), 1); // mono
      expect(data.getUint32(24, Endian.little), 24000);
      expect(data.getUint32(28, Endian.little), 24000 * 2); // byte rate
      expect(data.getUint16(32, Endian.little), 2); // block align
      expect(data.getUint16(34, Endian.little), 16); // bits per sample
      expect(_ascii(wav, 36), 'data');
      expect(data.getUint32(40, Endian.little), pcm.length);
    });

    test(
      'keeps the payload byte-for-byte and honours stereo/rate overrides',
      () {
        final pcm = _pcm(16);
        final wav = pcm16ToWav(pcm, sampleRate: 48000, channels: 2);

        expect(wav.sublist(44), pcm);
        final data = ByteData.sublistView(wav);
        expect(data.getUint16(22, Endian.little), 2);
        expect(data.getUint32(24, Endian.little), 48000);
        expect(data.getUint32(28, Endian.little), 48000 * 4);
        expect(data.getUint16(32, Endian.little), 4);
      },
    );

    test('an empty payload still produces a decodable header', () async {
      final wav = pcm16ToWav(Uint8List(0));

      expect(wav.length, 44);
      expect(await wavToPcm(wav), isEmpty);
    });
  });

  group('wavToPcm', () {
    test('round-trips the payload of a generated WAV', () async {
      final pcm = _pcm(64);
      expect(await wavToPcm(pcm16ToWav(pcm)), pcm);
    });

    test('skips unknown chunks before the data chunk', () async {
      final payload = _pcm(4).toList();
      final wav = _riff(<({String id, List<int> body})>[
        (id: 'LIST', body: List<int>.filled(40, 0)),
        (id: 'data', body: payload),
      ]);

      expect(await wavToPcm(wav), payload);
    });

    test('reports a buffer that is too small to hold a header', () async {
      await expectLater(
        wavToPcm(Uint8List(43)),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('File too small'),
          ),
        ),
      );
    });

    test('reports a missing RIFF magic', () async {
      final wav = pcm16ToWav(_pcm(4))..setRange(0, 4, 'WAVX'.codeUnits);
      await expectLater(
        wavToPcm(wav),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Missing RIFF header'),
          ),
        ),
      );
    });

    test('reports a missing WAVE magic', () async {
      final wav = pcm16ToWav(_pcm(4))..setRange(8, 12, 'AVIX'.codeUnits);
      await expectLater(
        wavToPcm(wav),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Missing WAVE header'),
          ),
        ),
      );
    });

    test('reports a data chunk that runs past the end of the buffer', () async {
      final wav = pcm16ToWav(_pcm(4));
      // Claim 4 kB of samples in a 52-byte file.
      ByteData.sublistView(wav).setUint32(40, 4096, Endian.little);

      await expectLater(
        wavToPcm(wav),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Corrupted data chunk'),
          ),
        ),
      );
    });

    test('reports a file with no data chunk', () async {
      final wav = _riff(<({String id, List<int> body})>[
        (id: 'LIST', body: List<int>.filled(40, 0)),
      ]);

      await expectLater(
        wavToPcm(wav),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('PCM data not found'),
          ),
        ),
      );
    });
  });
}
