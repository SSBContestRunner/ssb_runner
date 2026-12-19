import 'dart:io';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/strict_json.dart';

final RegExp _canonicalVersion = RegExp(r'^[1-9][0-9]*$');
final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Unique key/digest binding for one trusted manifest version.
class TrustedVersionBinding {
  const new({
    required this.manifestVersion,
    required this.keyId,
    required this.alg,
    required this.publicKeyBase64Url,
    required this.manifestSha256,
    required this.acceptExisting,
    required this.issueNew,
  });

  final int manifestVersion;
  final String keyId;
  final String alg;

  /// Raw Ed25519 public key encoded as unpadded base64url, when configured.
  final String? publicKeyBase64Url;

  /// Optional fixed digest of the canonical manifest bytes.
  final String? manifestSha256;
  final bool acceptExisting;
  final bool issueNew;

  Map<String, Object?> toJson() => <String, Object?>{
    'keyId': keyId,
    'alg': alg,
    if (publicKeyBase64Url != null) 'publicKey': publicKeyBase64Url,
    if (manifestSha256 != null) 'manifestSha256': manifestSha256,
    'acceptExisting': acceptExisting,
    'issueNew': issueNew,
  };
}

/// Read-only trust configuration (Protocol v1 §8).
///
/// Every allowed `manifestVersion` binds to exactly one key/digest. The
/// `acceptExisting` and `issueNew` sets are independent: revoking a version
/// removes it from new issuance while already issued tickets keep verifying
/// until their audit window ends.
class TrustConfig {
  new({
    required this.minManifestVersion,
    required Map<int, TrustedVersionBinding> versions,
    this.configError,
  }) : versions = Map.unmodifiable(versions);

  /// Fail-closed placeholder: every evaluation denies.
  factory denyAll({required String error}) {
    return TrustConfig(
      minManifestVersion: 1,
      versions: const <int, TrustedVersionBinding>{},
      configError: error,
    );
  }

  factory fromJsonString(String source) {
    final decoded = jsonDecodeStrict(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Trust config root must be an object');
    }
    return TrustConfig.fromJson(decoded);
  }

  factory fromJson(Map<String, Object?> json) {
    _requireExactKeys(json, const <String>{
      'minManifestVersion',
      'versions',
    }, 'trustConfig');
    final minVersion = json['minManifestVersion'];
    if (minVersion is! int || minVersion < 1) {
      throw const FormatException(
        'trustConfig.minManifestVersion must be an integer >= 1',
      );
    }
    final versionsRaw = json['versions'];
    if (versionsRaw is! Map<String, Object?>) {
      throw const FormatException('trustConfig.versions must be an object');
    }
    final bindings = <int, TrustedVersionBinding>{};
    for (final entry in versionsRaw.entries) {
      final key = entry.key;
      if (!_canonicalVersion.hasMatch(key)) {
        throw FormatException(
          'trustConfig.versions key is not a canonical version: "$key"',
        );
      }
      final version = int.parse(key);
      if (bindings.containsKey(version)) {
        throw FormatException(
          'trustConfig binds manifestVersion $version more than once',
        );
      }
      final rawBinding = entry.value;
      if (rawBinding is! Map<String, Object?>) {
        throw FormatException('trustConfig.versions[$key] must be an object');
      }
      bindings[version] = _parseBinding(version, rawBinding);
    }
    return TrustConfig(minManifestVersion: minVersion, versions: bindings);
  }

  final int minManifestVersion;
  final Map<int, TrustedVersionBinding> versions;

  /// Non-null when this instance is the fail-closed placeholder.
  final String? configError;

  bool get isUsable => configError == null && versions.isNotEmpty;

  TrustedVersionBinding? bindingFor(int manifestVersion) =>
      versions[manifestVersion];

  /// Revokes [manifestVersion] from new issuance only; existing tickets keep
  /// verifying through `acceptExisting`.
  TrustConfig withIssueNewDisabled(int manifestVersion) {
    final binding = versions[manifestVersion];
    if (binding == null) {
      throw ArgumentError.value(manifestVersion, 'manifestVersion');
    }
    return _copyWith(manifestVersion, _bindingWith(binding, issueNew: false));
  }

  /// Retires [manifestVersion] completely: neither new issuance nor existing
  /// tickets accept it after this change.
  TrustConfig withVersionRetired(int manifestVersion) {
    final binding = versions[manifestVersion];
    if (binding == null) {
      throw ArgumentError.value(manifestVersion, 'manifestVersion');
    }
    return _copyWith(
      manifestVersion,
      _bindingWith(binding, acceptExisting: false, issueNew: false),
    );
  }

  /// Raises `minManifestVersion` monotonically; lowering is rejected.
  TrustConfig withMinManifestVersionRaised(int newMinManifestVersion) {
    if (newMinManifestVersion < minManifestVersion) {
      throw ArgumentError.value(
        newMinManifestVersion,
        'newMinManifestVersion',
        'MIN_MANIFEST_VERSION may only rise',
      );
    }
    return TrustConfig(
      minManifestVersion: newMinManifestVersion,
      versions: versions,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'minManifestVersion': minManifestVersion,
    'versions': <String, Object?>{
      for (final version in versions.keys.toList()..sort())
        version.toString(): versions[version]!.toJson(),
    },
  };

  TrustConfig _copyWith(int version, TrustedVersionBinding replacement) {
    return TrustConfig(
      minManifestVersion: minManifestVersion,
      versions: <int, TrustedVersionBinding>{...versions, version: replacement},
    );
  }

  TrustedVersionBinding _bindingWith(
    TrustedVersionBinding binding, {
    bool? acceptExisting,
    bool? issueNew,
  }) {
    return TrustedVersionBinding(
      manifestVersion: binding.manifestVersion,
      keyId: binding.keyId,
      alg: binding.alg,
      publicKeyBase64Url: binding.publicKeyBase64Url,
      manifestSha256: binding.manifestSha256,
      acceptExisting: acceptExisting ?? binding.acceptExisting,
      issueNew: issueNew ?? binding.issueNew,
    );
  }
}

TrustedVersionBinding _parseBinding(int version, Map<String, Object?> raw) {
  const allowedKeys = <String>{
    'keyId',
    'alg',
    'publicKey',
    'manifestSha256',
    'acceptExisting',
    'issueNew',
  };
  for (final key in raw.keys) {
    if (!allowedKeys.contains(key)) {
      throw FormatException(
        'trustConfig.versions[$version] has unknown field $key',
      );
    }
  }
  final keyId = raw['keyId'];
  final alg = raw['alg'];
  final acceptExisting = raw['acceptExisting'];
  final issueNew = raw['issueNew'];
  final publicKey = raw['publicKey'];
  final manifestSha256 = raw['manifestSha256'];
  if (keyId is! String || keyId.isEmpty) {
    throw FormatException('trustConfig.versions[$version].keyId is invalid');
  }
  if (alg is! String || !kManifestAlgorithms.contains(alg)) {
    throw FormatException('trustConfig.versions[$version].alg is invalid');
  }
  if (acceptExisting is! bool || issueNew is! bool) {
    throw FormatException(
      'trustConfig.versions[$version] must set acceptExisting and issueNew',
    );
  }
  if (publicKey == null && manifestSha256 == null) {
    throw FormatException(
      'trustConfig.versions[$version] needs publicKey or manifestSha256',
    );
  }
  String? validatedPublicKey;
  if (publicKey != null) {
    if (publicKey is! String) {
      throw FormatException(
        'trustConfig.versions[$version].publicKey must be a string',
      );
    }
    final decoded = decodeBase64UrlNoPad(publicKey);
    if (decoded == null || decoded.length != 32) {
      throw FormatException(
        'trustConfig.versions[$version].publicKey must be 32-byte base64url',
      );
    }
    if (alg != 'Ed25519') {
      throw FormatException(
        'trustConfig.versions[$version] publicKey only supports Ed25519',
      );
    }
    validatedPublicKey = publicKey;
  }
  String? validatedDigest;
  if (manifestSha256 != null) {
    if (manifestSha256 is! String || !_hex64.hasMatch(manifestSha256)) {
      throw FormatException(
        'trustConfig.versions[$version].manifestSha256 must be 64 hex',
      );
    }
    validatedDigest = manifestSha256;
  }
  return TrustedVersionBinding(
    manifestVersion: version,
    keyId: keyId,
    alg: alg,
    publicKeyBase64Url: validatedPublicKey,
    manifestSha256: validatedDigest,
    acceptExisting: acceptExisting,
    issueNew: issueNew,
  );
}

void _requireExactKeys(
  Map<String, Object?> json,
  Set<String> expected,
  String label,
) {
  if (json.length != expected.length || !expected.every(json.containsKey)) {
    throw FormatException('$label must contain exactly ${expected.join(', ')}');
  }
}

/// Strict loader: throws on missing, invalid or duplicate-key configuration.
TrustConfig loadTrustConfigStrict(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError('Trust config not found: $path');
  }
  return TrustConfig.fromJsonString(file.readAsStringSync());
}

/// Fail-closed loader: any read, parse or validation error yields a config that
/// denies every manifest.
TrustConfig loadTrustConfigFailClosed(String path) {
  try {
    return loadTrustConfigStrict(path);
  } on Object catch (error) {
    return TrustConfig.denyAll(error: '$error');
  }
}
