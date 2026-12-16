import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/platform/update/update_platform.dart';
import 'package:ssb_runner/state/contest/contest_core_providers.dart';
import 'package:ssb_runner/update/update.dart';

/// Resolves the native update services once per session; null on the web.
final updatePlatformServicesProvider = FutureProvider<UpdatePlatformServices?>(
  (ref) => createUpdatePlatformServices(),
);

/// Update signing keys trusted by this build.
final updateTrustedKeysProvider = Provider<List<TrustedUpdateKey>>(
  (ref) => trustedUpdateKeys,
);

/// Wall clock seam for scheduling and throttling tests.
final updateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Stops a live training run and waits for pending saves before installing.
final updateSessionBarrierProvider = Provider<Future<bool> Function()>((ref) {
  return () => ref.read(contestManagerProvider).stopForUpdateInstall();
});

/// Installed build read from startup metadata.
final updateInstalledProvider = Provider<InstalledRelease>((ref) {
  return InstalledRelease(
    version: parseCoreVersion(AppInfo.version),
    buildNumber: parseBuildNumber(AppInfo.buildNumber),
  );
});
