import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('warm-up includes common exchange clips, not only characters', () async {
    resetAudioCachesForTest();

    await AudioLoader().warmUp(
      const AudioWarmUpRequest(
        accentDirs: <String>['Global'],
        phonicType: PhonicType.standard,
        progress: AudioWarmUpProgress(
          stage: 'idle_primary',
          reportProgress: false,
        ),
      ),
    );

    expect(isPcmCached('Global/Common/CQ.mp3'), isTrue);
    expect(isPcmCached('Global/Common/EXCH.mp3'), isTrue);
    expect(isPcmCached('Global/ICAO/A.mp3'), isTrue);
  });

  test('a second warm-up is a no-op once the clips are cached', () async {
    resetAudioCachesForTest();

    await AudioLoader().warmUp(
      const AudioWarmUpRequest(
        accentDirs: <String>['Global'],
        phonicType: PhonicType.standard,
        progress: AudioWarmUpProgress(
          stage: 'idle_primary',
          reportProgress: false,
        ),
      ),
    );
    final firstPass = audioLoadStats();

    await AudioLoader().warmUp(
      const AudioWarmUpRequest(
        accentDirs: <String>['Global'],
        phonicType: PhonicType.standard,
        progress: AudioWarmUpProgress(
          stage: 'idle_secondary',
          reportProgress: false,
        ),
      ),
    );
    final secondPass = audioLoadStats();

    expect(secondPass.loads, firstPass.loads);
  });
}
