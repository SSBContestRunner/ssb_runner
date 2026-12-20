import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/capabilities.dart';

void main() {
  tearDown(PlatformCapabilities.resetForTesting);

  test('the VM reports the desktop capability matrix', () {
    expect(PlatformCapabilities.isWeb, isFalse);
    expect(PlatformCapabilities.hasNativeWindow, isTrue);
    expect(PlatformCapabilities.supportsImmersiveInput, isFalse);
    expect(PlatformCapabilities.supportsSaveDialog, isTrue);
    expect(PlatformCapabilities.supportsStoragePersistence, isFalse);
    expect(PlatformCapabilities.supportsAudioOutputMonitoring, isTrue);
    expect(PlatformCapabilities.pausesWhenHidden, isFalse);
  });

  test('the web override flips every derived capability', () {
    PlatformCapabilities.debugIsWebOverride = true;

    expect(PlatformCapabilities.isWeb, isTrue);
    expect(PlatformCapabilities.hasNativeWindow, isFalse);
    expect(PlatformCapabilities.supportsImmersiveInput, isTrue);
    expect(PlatformCapabilities.supportsSaveDialog, isFalse);
    expect(PlatformCapabilities.supportsStoragePersistence, isTrue);
    expect(PlatformCapabilities.supportsAudioOutputMonitoring, isFalse);
    expect(PlatformCapabilities.pausesWhenHidden, isTrue);
  });

  test('the desktop override restores the native matrix', () {
    PlatformCapabilities.debugIsWebOverride = false;

    expect(PlatformCapabilities.isWeb, isFalse);
    expect(PlatformCapabilities.hasNativeWindow, isTrue);
    expect(PlatformCapabilities.supportsSaveDialog, isTrue);
    expect(PlatformCapabilities.supportsAudioOutputMonitoring, isTrue);
  });

  test('resetForTesting drops the override', () {
    PlatformCapabilities.debugIsWebOverride = true;
    PlatformCapabilities.resetForTesting();

    expect(PlatformCapabilities.debugIsWebOverride, isNull);
    expect(PlatformCapabilities.isWeb, isFalse);
  });
}
