import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';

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

  /// Makes every asset read fail: no manifest, and unusable clip bytes.
  ///
  /// [undecodable] serves junk instead of failing the read, which drives the
  /// decoder-error path rather than the missing-asset path.
  void breakAssetBundle({bool undecodable = false}) {
    final garbage = Uint8List.fromList(List<int>.generate(64, (i) => i));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final key = String.fromCharCodes(message!.buffer.asUint8List());
          if (key.contains('AssetManifest') || !undecodable) {
            return null;
          }
          return ByteData.sublistView(garbage);
        });
  }

  test('loadAudio plays a common clip from the accent directory', () async {
    final loader = AudioLoader();

    final pcm = await loader.loadAudio('US', CommonPayload(fileName: 'CQ.mp3'));

    expect(pcm, isNotEmpty);
  });

  test('loadAudio concatenates a callsign one clip per character', () async {
    final loader = AudioLoader();

    final one = await loader.loadAudio(
      'US',
      CallsignPayload(callsign: 'K', phonicType: PhonicType.standard),
    );
    final two = await loader.loadAudio(
      'US',
      CallsignPayload(callsign: 'K1', phonicType: PhonicType.standard),
    );

    expect(one, isNotEmpty);
    // The digit clip is appended to the letter clip rather than replacing it.
    expect(two.length, greaterThan(one.length));
    expect(two.sublist(0, one.length), one);
  });

  test('an accent without any RST clip is skipped with a warning', () async {
    breakAssetBundle();
    final loader = AudioLoader();

    final pcm = await loader.loadReplayRstAudio('XX');

    expect(pcm, isEmpty);
    expect(logged('replay RST audio missing'), isTrue);
  });

  test('warmUp falls back to the static list and throttles while playing', () async {
    breakAssetBundle(undecodable: true);
    final loader = AudioLoader();

    await loader.warmUp(
      AudioWarmUpRequest(
        accentDirs: const <String>['US'],
        phonicType: PhonicType.standard,
        progress: AudioWarmUpProgress(isPlaying: () => true),
      ),
    );

    expect(loader.warmingUp.value, isFalse);
    // Every clip failed to decode, which is logged per clip instead of aborting
    // the whole warm-up.
    expect(logged('audio warm-up clip failed'), isTrue);
    // The static fallback list replaced the missing manifest, and the run was
    // throttled because a voice was audible.
    final finished = loggerRecorder.diagnosticLines.firstWhere(
      (line) => line.contains('audio warm-up finished'),
    );
    expect(finished, contains('throttled=true'));
    expect(finished, contains('concurrency=1'));
  });

  test(
    'mixed phonics without a session random still resolve to a real set',
    () {
      final loader = AudioLoader();

      final dirs = loader.resolvePhonicDirs('US', 'K1', PhonicType.mixed);

      expect(dirs, hasLength(2));
      expect(dirs.first, isIn(<String>['ICAO', 'Location', 'Alphabet']));
      expect(dirs[1], 'Number');
    },
  );

  test('a slash and digits map to the fixed clip directories', () {
    final loader = AudioLoader();

    expect(loader.resolvePhonicDirs('US', '/', PhonicType.standard), [
      'Common',
    ]);
    expect(loader.resolvePhonicDirs('US', '07', PhonicType.location), [
      'Number',
      'Number',
    ]);
    // The operator's own accent always uses the neutral ICAO set.
    expect(loader.resolvePhonicDirs('Global', 'AB', PhonicType.location), [
      'ICAO',
      'ICAO',
    ]);
  });

  test(
    'an accent that lost a phonic letter falls back to its ICAO clip',
    () async {
      final loader = AudioLoader();

      final pcm = await loader.loadAudio(
        'RU',
        CallsignPayload(callsign: 'H', phonicType: PhonicType.location),
      );

      expect(pcm, isNotEmpty);
    },
  );
}
