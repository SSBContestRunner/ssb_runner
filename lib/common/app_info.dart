import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Deployment channel for web builds (injected at build time via `--dart-define`).
enum ReleaseChannel { stable, nightly, local }

const String _envGitCommit = String.fromEnvironment('APP_GIT_COMMIT');
const String _envReleaseChannel = String.fromEnvironment('APP_RELEASE_CHANNEL');
const String _envChannelSwitchUrl = String.fromEnvironment(
  'APP_CHANNEL_SWITCH_URL',
);
const String _envRepoUrl = String.fromEnvironment(
  'APP_REPO_URL',
  defaultValue: 'https://github.com/SSBContestRunner/ssb_runner',
);
const String _envShareBaseUrl = String.fromEnvironment('APP_SHARE_BASE_URL');
const String _envWebBaseUrl = String.fromEnvironment('APP_WEB_BASE_URL');

final RegExp _gitCommitPattern = RegExp(
  r'^[0-9a-f]{7,40}$',
  caseSensitive: false,
);

/// Package and build metadata shown in the UI and attached to diagnostics.
///
/// [apply] runs once during startup, after the first frame, so widgets can
/// read the values synchronously instead of waiting on the platform channel.
abstract final class AppInfo {
  static String? version;
  static String? buildNumber;

  static String? _testGitCommit;
  static String? _testReleaseChannel;
  static String? _testChannelSwitchUrl;
  static String? _testRepoUrl;

  /// Stores metadata that was already read for the session header. A `null`
  /// [info] leaves both fields null so callers fall back instead of crashing
  /// when the plugin is unavailable.
  static void apply(PackageInfo? info) {
    version = info?.version;
    buildNumber = info?.buildNumber;
  }

  /// Overrides compile-time build metadata for unit and widget tests.
  @visibleForTesting
  static void debugOverrideBuildInfo({
    String? gitCommit,
    String? releaseChannel,
    String? channelSwitchUrl,
    String? repoUrl,
  }) {
    _testGitCommit = gitCommit;
    _testReleaseChannel = releaseChannel;
    _testChannelSwitchUrl = channelSwitchUrl;
    _testRepoUrl = repoUrl;
  }

  /// Clears test overrides installed by [debugOverrideBuildInfo].
  @visibleForTesting
  static void debugResetBuildInfo() {
    _testGitCommit = null;
    _testReleaseChannel = null;
    _testChannelSwitchUrl = null;
    _testRepoUrl = null;
  }

  /// Full hexadecimal Git commit SHA injected at build time, or `null`.
  static String? get gitCommit {
    final raw = (_testGitCommit ?? _envGitCommit).trim();
    if (!_gitCommitPattern.hasMatch(raw)) {
      return null;
    }
    return raw.toLowerCase();
  }

  /// Short 7-character Git commit SHA, or `null` when unavailable.
  static String? get gitCommitShort {
    final full = gitCommit;
    if (full == null) {
      return null;
    }
    return full.length > 7 ? full.substring(0, 7) : full;
  }

  /// Release channel injected at build time (`stable`, `nightly`, or `local`).
  static ReleaseChannel get channel {
    final raw = (_testReleaseChannel ?? _envReleaseChannel)
        .trim()
        .toLowerCase();
    return switch (raw) {
      'stable' => ReleaseChannel.stable,
      'nightly' => ReleaseChannel.nightly,
      _ => ReleaseChannel.local,
    };
  }

  static bool get isNightly => channel == ReleaseChannel.nightly;

  static bool get isStable => channel == ReleaseChannel.stable;

  /// Base URL of the static share landing page (`s.ssbrunner.com`).
  ///
  /// The Nightly web build resolves to `s-nightly.ssbrunner.com`; desktop
  /// releases and the Stable web build use `APP_SHARE_BASE_URL` or the default.
  static String get shareBaseUri {
    final raw = _envShareBaseUrl.trim();
    if (raw.isNotEmpty) return raw;
    return isNightly
        ? 'https://s-nightly.ssbrunner.com'
        : 'https://s.ssbrunner.com';
  }

  /// Base URL of the web trainer used by the challenge deep link.
  static String get webBaseUrl {
    final raw = _envWebBaseUrl.trim();
    if (raw.isNotEmpty) return raw;
    return isNightly
        ? 'https://nightly.ssbrunner.com'
        : 'https://app.ssbrunner.com';
  }

  /// GitHub commit URL for this build, or `null` if no commit SHA was injected.
  static Uri? get commitUri {
    final full = gitCommit;
    if (full == null) {
      return null;
    }
    final repoRaw = (_testRepoUrl ?? _envRepoUrl).trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    final base = Uri.tryParse(repoRaw);
    if (base == null || base.scheme != 'https' || base.host.isEmpty) {
      return null;
    }
    return Uri.tryParse('$repoRaw/commit/$full');
  }

  /// URL of the counterpart release channel (e.g. Stable <-> Nightly), or `null`.
  static Uri? get channelSwitchUri {
    final raw = (_testChannelSwitchUrl ?? _envChannelSwitchUrl).trim();
    if (raw.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  /// `v0.2.1·201003`, or `—` when the metadata could not be read.
  static String get display {
    final version = AppInfo.version;
    if (version == null || version.isEmpty) {
      return '—';
    }

    final buildNumber = AppInfo.buildNumber;
    if (buildNumber == null || buildNumber.isEmpty) {
      return 'v$version';
    }

    return 'v$version·$buildNumber';
  }

  /// Compact version label (`v0.4.0`), or `—` when unavailable.
  static String get shortVersion {
    final version = AppInfo.version;
    if (version == null || version.isEmpty) {
      return '—';
    }
    return 'v$version';
  }
}
