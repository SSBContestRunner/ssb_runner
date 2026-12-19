import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/strict_json.dart';
import 'package:ssb_leaderboard_packs/src/trust_config.dart';

/// One manifest entry pointing at a content-addressed pack object.
class ManifestEntry {
  const new({
    required this.packHash,
    required this.objectKey,
    required this.length,
    required this.maxScore,
    required this.stationContinent,
    required this.variantNonce,
  });

  factory fromPack(RankedPack pack) => ManifestEntry(
    packHash: pack.packHash,
    objectKey: pack.objectKey,
    length: pack.packLength,
    maxScore: pack.maxScore,
    stationContinent: pack.stationContinent,
    variantNonce: pack.variantNonce,
  );

  factory fromJson(Map<String, Object?> json) {
    final packHash = json['packHash'];
    final objectKey = json['objectKey'];
    final length = json['length'];
    final maxScore = json['maxScore'];
    final stationContinent = json['stationContinent'];
    final variantNonce = json['variantNonce'];
    if (packHash is! String ||
        objectKey is! String ||
        length is! int ||
        maxScore is! int ||
        stationContinent is! String ||
        variantNonce is! String) {
      throw const FormatException('Invalid manifest entry field types');
    }
    return ManifestEntry(
      packHash: packHash,
      objectKey: objectKey,
      length: length,
      maxScore: maxScore,
      stationContinent: stationContinent,
      variantNonce: variantNonce,
    );
  }

  final String packHash;
  final String objectKey;
  final int length;
  final int maxScore;
  final String stationContinent;
  final String variantNonce;

  Map<String, Object?> toJson() => <String, Object?>{
    'packHash': packHash,
    'objectKey': objectKey,
    'length': length,
    'maxScore': maxScore,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
  };
}

/// Builds the canonical unsigned manifest map with entries sorted by packHash.
Map<String, Object?> buildUnsignedManifest({
  required List<ManifestEntry> entries,
  required int manifestVersion,
  required int issuedAt,
  required int expiresAt,
  required int minManifestVersion,
  String alg = 'Ed25519',
}) {
  final sorted = List<ManifestEntry>.of(entries)
    ..sort((a, b) => a.packHash.compareTo(b.packHash));
  for (var i = 1; i < sorted.length; i++) {
    if (sorted[i].packHash == sorted[i - 1].packHash) {
      throw FormatException(
        'Duplicate manifest packHash: ${sorted[i].packHash}',
      );
    }
  }
  final manifest = <String, Object?>{
    'alg': alg,
    'manifestVersion': manifestVersion,
    'issuedAt': issuedAt,
    'expiresAt': expiresAt,
    'minManifestVersion': minManifestVersion,
    'entries': <Object?>[for (final entry in sorted) entry.toJson()],
  };
  // Validate through the core canonicalizer so malformed fields fail early.
  canonicalManifestBytes(manifest);
  return manifest;
}

/// A signing key loaded from a local JSON file. Production keys stay offline
/// and are never embedded in CI or the pack tool.
class SigningKey {
  const new({
    required this.keyId,
    required this.alg,
    required this.seed,
    required this.publicKeyBase64Url,
  });

  factory fromJson(Map<String, Object?> json, {String source = 'key file'}) {
    final keyId = json['keyId'];
    final alg = json['alg'];
    final seedHex = json['seedHex'];
    final publicKey = json['publicKeyBase64Url'];
    if (keyId is! String ||
        keyId.isEmpty ||
        alg is! String ||
        alg != 'Ed25519' ||
        seedHex is! String ||
        publicKey is! String) {
      throw FormatException('$source is not an Ed25519 signing key');
    }
    final seed = _decodeSeedHex(seedHex);
    return SigningKey(
      keyId: keyId,
      alg: alg,
      seed: seed,
      publicKeyBase64Url: publicKey,
    );
  }

  final String keyId;
  final String alg;
  final Uint8List seed;
  final String publicKeyBase64Url;

  /// Reads and validates a signing key file and checks that its public key
  /// matches the seed.
  static Future<SigningKey> load(String path) async {
    final file = File(path);
    if (!file.existsSync()) {
      throw StateError('Signing key file not found: $path');
    }
    final decoded = jsonDecodeStrict(file.readAsStringSync());
    if (decoded is! Map<String, Object?>) {
      throw FormatException('Signing key file is not a JSON object: $path');
    }
    final key = SigningKey.fromJson(decoded, source: path);
    final derived = await ed25519PublicKeyFromSeed(key.seed);
    final actual = encodeBase64UrlNoPad(derived);
    if (actual != key.publicKeyBase64Url) {
      throw FormatException(
        'Signing key publicKeyBase64Url does not match seedHex in $path',
      );
    }
    return key;
  }
}

Uint8List _decodeSeedHex(String hex) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
    throw const FormatException('seedHex must be 64 lower-case hex characters');
  }
  final bytes = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}

/// Signs [unsignedManifest] and returns the flat signed document
/// (`unsigned fields + signature`), self-verified before returning.
Future<Map<String, Object?>> signUnsignedManifestDocument({
  required Map<String, Object?> unsignedManifest,
  required SigningKey key,
}) async {
  final bytes = canonicalManifestBytes(unsignedManifest);
  final signature = await signManifestBytes(bytes, key.seed);
  final signed = <String, Object?>{
    ...unsignedManifest,
    'signature': encodeBase64UrlNoPad(signature),
  };
  final verified = await verifyManifestSignature(
    manifest: signed,
    publicKeyBase64Url: key.publicKeyBase64Url,
  );
  if (!verified) {
    throw StateError('Newly signed manifest failed self-verification');
  }
  return signed;
}

/// Re-signs the pack entries of [existingManifest] into a new manifest version
/// without rebuilding any pack.
///
/// The existing document may be signed or unsigned. Its entries are validated
/// and carried over unchanged; `newManifestVersion` must be greater than the
/// existing version so the old manifest keeps serving already issued tickets.
Future<Map<String, Object?>> rotateSignedManifest({
  required Map<String, Object?> existingManifest,
  required int newManifestVersion,
  required int issuedAt,
  required int expiresAt,
  required int minManifestVersion,
  required SigningKey key,
  String alg = 'Ed25519',
}) async {
  final existingUnsigned = unsignedManifestPart(existingManifest);
  final existingVersion = existingUnsigned['manifestVersion']! as int;
  if (newManifestVersion <= existingVersion) {
    throw ArgumentError.value(
      newManifestVersion,
      'newManifestVersion',
      'must be greater than existing manifestVersion $existingVersion',
    );
  }
  final rawEntries = existingUnsigned['entries']! as List<Object?>;
  final entries = <ManifestEntry>[
    for (final raw in rawEntries)
      ManifestEntry.fromJson(raw! as Map<String, Object?>),
  ];
  final unsigned = buildUnsignedManifest(
    entries: entries,
    manifestVersion: newManifestVersion,
    issuedAt: issuedAt,
    expiresAt: expiresAt,
    minManifestVersion: minManifestVersion,
    alg: alg,
  );
  return await signUnsignedManifestDocument(
    unsignedManifest: unsigned,
    key: key,
  );
}

/// Result of verifying a signed manifest against a trust configuration.
class ManifestTrustDecision {
  const new({
    required this.manifestVersion,
    required this.keyId,
    required this.signatureVerified,
    required this.bindingVerified,
    required this.trustedForExisting,
    required this.trustedForNewIssuance,
    required this.reasons,
  });

  final int? manifestVersion;
  final String? keyId;

  /// True when the Ed25519 signature verified against the bound public key.
  final bool signatureVerified;

  /// True when every configured binding (public key and/or digest) passed.
  final bool bindingVerified;
  final bool trustedForExisting;
  final bool trustedForNewIssuance;

  /// Machine reasons for any denial or missing capability.
  final List<String> reasons;

  Map<String, Object?> toJson() => <String, Object?>{
    'manifestVersion': manifestVersion,
    'keyId': keyId,
    'signatureVerified': signatureVerified,
    'bindingVerified': bindingVerified,
    'trustedForExisting': trustedForExisting,
    'trustedForNewIssuance': trustedForNewIssuance,
    'reasons': reasons,
  };
}

/// Evaluates a signed manifest against [trustConfig] (Protocol v1 §8).
///
/// `acceptExisting` and `issueNew` are checked separately. When [now] is
/// given, the manifest validity window is enforced as well. The version to key
/// binding, minimum version, validity and set membership are evaluated fresh
/// on every call.
Future<ManifestTrustDecision> verifyManifestWithTrust({
  required Map<String, Object?> manifest,
  required TrustConfig trustConfig,
  int? now,
}) async {
  if (trustConfig.configError != null) {
    return const ManifestTrustDecision(
      manifestVersion: null,
      keyId: null,
      signatureVerified: false,
      bindingVerified: false,
      trustedForExisting: false,
      trustedForNewIssuance: false,
      reasons: <String>['trust_config_invalid'],
    );
  }
  final Map<String, Object?> unsigned;
  final Uint8List canonicalBytes;
  try {
    unsigned = unsignedManifestPart(manifest);
    canonicalBytes = canonicalManifestBytes(unsigned);
  } on FormatException {
    return const ManifestTrustDecision(
      manifestVersion: null,
      keyId: null,
      signatureVerified: false,
      bindingVerified: false,
      trustedForExisting: false,
      trustedForNewIssuance: false,
      reasons: <String>['manifest_invalid'],
    );
  }
  final version = unsigned['manifestVersion']! as int;
  final minManifestVersion = unsigned['minManifestVersion']! as int;
  final issuedAt = unsigned['issuedAt']! as int;
  final expiresAt = unsigned['expiresAt']! as int;
  final reasons = <String>[];
  if (version < minManifestVersion) {
    reasons.add('manifest_below_own_min_version');
  }
  if (version < trustConfig.minManifestVersion) {
    reasons.add('min_manifest_version');
  }
  final binding = trustConfig.bindingFor(version);
  if (binding == null) {
    reasons.add('version_unknown');
    return ManifestTrustDecision(
      manifestVersion: version,
      keyId: null,
      signatureVerified: false,
      bindingVerified: false,
      trustedForExisting: false,
      trustedForNewIssuance: false,
      reasons: reasons,
    );
  }
  if (binding.alg != unsigned['alg']) {
    reasons.add('alg_mismatch');
  }
  var signatureVerified = false;
  var digestVerified = true;
  if (binding.publicKeyBase64Url != null) {
    if (binding.alg == unsigned['alg']) {
      signatureVerified = await verifyManifestSignature(
        manifest: manifest,
        publicKeyBase64Url: binding.publicKeyBase64Url!,
      );
    }
    if (!signatureVerified) {
      reasons.add('signature_invalid');
    }
  }
  if (binding.manifestSha256 != null) {
    digestVerified = sha256Hex(canonicalBytes) == binding.manifestSha256;
    if (!digestVerified) {
      reasons.add('digest_mismatch');
    }
  }
  final bindingVerified =
      (binding.publicKeyBase64Url == null || signatureVerified) &&
      (binding.manifestSha256 == null || digestVerified);
  if (now != null) {
    if (now < issuedAt) {
      reasons.add('manifest_not_yet_valid');
    }
    if (now > expiresAt) {
      reasons.add('manifest_expired');
    }
  }
  final trustedBase = reasons.isEmpty && bindingVerified;
  final existing = trustedBase && binding.acceptExisting;
  final newIssuance = trustedBase && binding.issueNew;
  if (trustedBase && !binding.acceptExisting) {
    reasons.add('not_in_accept_existing');
  }
  if (trustedBase && !binding.issueNew) {
    reasons.add('not_in_issue_new');
  }
  return ManifestTrustDecision(
    manifestVersion: version,
    keyId: binding.keyId,
    signatureVerified: signatureVerified,
    bindingVerified: bindingVerified,
    trustedForExisting: existing,
    trustedForNewIssuance: newIssuance,
    reasons: List.unmodifiable(reasons),
  );
}

/// Reads a manifest JSON file with duplicate-key rejection.
Map<String, Object?> readManifestDocument(String path) {
  final decoded = jsonDecodeStrict(File(path).readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw FormatException('Manifest file is not a JSON object: $path');
  }
  return decoded;
}

/// Writes a manifest JSON document deterministically.
void writeManifestDocument(String path, Map<String, Object?> manifest) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  const encoder = JsonEncoder.withIndent('  ');
  file.writeAsStringSync('${encoder.convert(manifest)}\n', flush: true);
}
