import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/app_info.dart';

void main() {
  tearDown(() {
    AppInfo.version = null;
    AppInfo.buildNumber = null;
    AppInfo.debugResetBuildInfo();
  });

  test('release channels map to their flags', () {
    AppInfo.debugOverrideBuildInfo(releaseChannel: 'stable');
    expect(AppInfo.channel, ReleaseChannel.stable);
    expect(AppInfo.isStable, isTrue);
    expect(AppInfo.isNightly, isFalse);

    AppInfo.debugOverrideBuildInfo(releaseChannel: 'nightly');
    expect(AppInfo.isStable, isFalse);
    expect(AppInfo.isNightly, isTrue);
  });

  test('display omits the separator when no build number was injected', () {
    AppInfo.version = '0.3.0';
    AppInfo.buildNumber = null;
    expect(AppInfo.display, 'v0.3.0');

    AppInfo.buildNumber = '';
    expect(AppInfo.display, 'v0.3.0');

    AppInfo.buildNumber = '300001';
    expect(AppInfo.display, 'v0.3.0·300001');
  });
}
