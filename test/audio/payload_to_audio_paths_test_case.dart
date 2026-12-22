import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';
import 'package:ssb_runner/logging/app_logger.dart';

Uint8List _pcm(int samples) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(index * 2, index * 100 - 2000, Endian.little);
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLogger loggerRecorder;

  setUp(() {
    loggerRecorder = AppLogger.memoryBacked();
    installLogger(loggerRecorder);
    resetAudioCachesForTest();
    // Drop the bundle's own cache so a mocked asset channel is actually used
    // instead of a manifest decoded by an earlier test.
    rootBundle.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    installLogger(AppLogger.consoleOnly());
    resetAudioCachesForTest();
    expect(AudioLoader.debugActiveWarmUpCount, 0);
  });

  bool logged(String needle) =>
      loggerRecorder.diagnosticLines.any((line) => line.contains(needle));

  test('a clip that no accent ships resolves to nothing', () async {
    expect(await loadAssetsPcmData('XX/Unknown/foo.mp3'), isEmpty);
    // A location clip falls back to the accent's ICAO set, which XX does not
    // have either.
    expect(await loadAssetsPcmData('XX/Location/A.mp3'), isEmpty);
    expect(audioLoadStats().requests, 2);
    expect(audioLoadStats().loads, 0);
  });

  test(
    'the exact loader reuses a decoded clip and shares in-flight reads',
    () async {
      const path = 'Global/Common/CQ.mp3';
      final first = await loadExactAssetsPcmData(path);
      expect(first, isNotEmpty);

      resetAudioLoadStats();
      final second = await loadExactAssetsPcmData(path);
      expect(second, same(first));
      expect(audioLoadStats().hits, 1);
      expect(audioLoadStats().loads, 0, reason: 'a cache hit must not decode');

      resetAudioLoadStats();
      const shared = 'Global/Common/NR.mp3';
      final results = await Future.wait(<Future<Uint8List>>[
        loadExactAssetsPcmData(shared),
        loadExactAssetsPcmData(shared),
      ]);
      expect(results.first, isNotEmpty);
      expect(results[1], same(results.first));
      // The second request joined the in-flight decode instead of starting one.
      expect(audioLoadStats().hits, 1);
      expect(audioLoadStats().loads, 1);
    },
  );

  test(
    'a shipped clip that cannot be read is logged and returns empty',
    () async {
      const path = 'Global/Common/NR.mp3';
      // Warm the (cached) manifest index first, then make every read fail.
      expect(await availableVoiceAssetPaths(), isNotNull);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/assets', (message) async => null);

      expect(await loadAssetsPcmData(path), isEmpty);

      expect(logged('audio asset missing'), isTrue);
      expect(isPcmCached(path), isFalse);
    },
  );

  test('a .wav path is decoded by the WAV reader', () async {
    final pcm = _pcm(32);
    final wav = pcm16ToWav(pcm);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final key = String.fromCharCodes(message!.buffer.asUint8List());
          if (key.contains('AssetManifest')) {
            return null;
          }
          return ByteData.sublistView(wav);
        });

    final decoded = await loadAssetsPcmData('Global/Common/probe.wav');

    expect(decoded, pcm);
  });

  test('a missing accent clip falls back to the neutral bundle', () async {
    // Global owns Common/Number/ICAO; an unknown accent borrows them.
    expect(await loadAssetsPcmData('XX/Common/CQ.mp3'), isNotEmpty);
    expect(await loadAssetsPcmData('XX/Number/0.mp3'), isNotEmpty);
    expect(await loadAssetsPcmData('XX/ICAO/A.mp3'), isNotEmpty);
    // RU ships no Alphabet/H, so the letter comes from RU's ICAO set.
    expect(await loadAssetsPcmData('RU/Alphabet/H.mp3'), isNotEmpty);
  });

  test('clip characters are classified as letters or numbers', () {
    expect('ABC'.isLetter(), isTrue);
    expect('AB1'.isLetter(), isFalse);
    expect('7'.isNumber(), isTrue);
    expect('A'.isNumber(), isFalse);
    expect('/'.isNumber(), isFalse);
  });
}
