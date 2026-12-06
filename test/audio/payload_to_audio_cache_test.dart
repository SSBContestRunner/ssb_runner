import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetAudioCachesForTest();
  });

  tearDown(() {
    resetAudioCachesForTest();
  });

  test('concurrent identical requests share one fetch and decode', () async {
    const path = 'Global/Common/CQ.mp3';
    final results = await Future.wait(<Future<void>>[
      loadAssetsPcmData(path),
      loadAssetsPcmData(path),
    ]);

    expect(results, hasLength(2));
    final stats = audioLoadStats();
    expect(stats.requests, 2);
    expect(stats.hits, 1);
    expect(stats.loads, 1);
  });

  test('LRU evicts the least recently used clip', () async {
    resetAudioCachesForTest(maxClips: 2);
    const first = 'Global/Common/CQ.mp3';
    const second = 'Global/Common/NR.mp3';
    const third = 'Global/Common/AGN.mp3';

    expect(await loadAssetsPcmData(first), isNotEmpty);
    expect(await loadAssetsPcmData(second), isNotEmpty);
    expect(isPcmCached(first), isTrue);
    expect(isPcmCached(second), isTrue);

    expect(await loadAssetsPcmData(third), isNotEmpty);
    expect(isPcmCached(first), isFalse);
    expect(isPcmCached(second), isTrue);
    expect(isPcmCached(third), isTrue);
  });

  test('a cache hit does not fetch again', () async {
    const path = 'Global/Common/CQ.mp3';
    await loadAssetsPcmData(path);
    final loads = audioLoadStats().loads;
    await loadAssetsPcmData(path);

    final stats = audioLoadStats();
    expect(stats.requests, 2);
    expect(stats.hits, 1);
    expect(stats.loads, loads);
  });
}
