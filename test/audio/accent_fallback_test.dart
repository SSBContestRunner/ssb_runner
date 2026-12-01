import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a missing accent clip falls back to the Global voice', () async {
    // RU has no EXCH.mp3, so this path exercises the fallback chain.
    final global = await loadAssetsPcmData('Global/Common/EXCH.mp3');
    final fallback = await loadAssetsPcmData('RU/Common/EXCH.mp3');

    expect(global, isNotEmpty);
    expect(fallback, global);
  });
}
