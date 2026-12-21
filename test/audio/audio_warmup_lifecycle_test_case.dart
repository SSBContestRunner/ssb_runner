import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'warmingUp is true until after the warm-up finished log is emitted',
    () async {
      resetAudioCachesForTest();
      final loggerRecorder = AppLogger.memoryBacked();
      installLogger(loggerRecorder);
      addTearDown(() {
        installLogger(AppLogger.consoleOnly());
        resetAudioCachesForTest();
      });

      final loader = AudioLoader();
      var finishedWhenCleared = false;
      loader.warmingUp.addListener(() {
        if (!loader.warmingUp.value) {
          finishedWhenCleared = loggerRecorder.diagnosticLines.any(
            (line) => line.contains('audio warm-up finished'),
          );
        }
      });

      final warmUp = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      expect(loader.warmingUp.value, isTrue);
      await warmUp;

      expect(loader.warmingUp.value, isFalse);
      expect(finishedWhenCleared, isTrue);
    },
  );
}
