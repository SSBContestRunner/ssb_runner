import 'package:ssb_runner/update/trusted_keys.dart';

/// Size, candidate-window and timeout limits for an update check.
class UpdateLimits {
  const new({
    this.maxCandidates = 8,
    this.metadataTimeout = const Duration(seconds: 5),
    this.manifestTimeout = const Duration(seconds: 10),
  });

  final int maxCandidates;
  final Duration metadataTimeout;
  final Duration manifestTimeout;
}

/// Immutable configuration of the update source.
class UpdateSourceConfig {
  const new({
    required this.appVersion,
    this.trustedKeys = trustedUpdateKeys,
    this.mirrorPrefixes = const [],
    this.limits = const UpdateLimits(),
  });

  final String appVersion;
  final List<TrustedUpdateKey> trustedKeys;

  /// Optional HTTPS mirror prefixes tried after the GitHub URL.
  final List<String> mirrorPrefixes;
  final UpdateLimits limits;
}
