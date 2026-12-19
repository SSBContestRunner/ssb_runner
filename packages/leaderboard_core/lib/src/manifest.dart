import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/json_helpers.dart';
import 'package:leaderboard_core/src/lbc1.dart';

const String _manifestDomain = 'lb:v1:manifest\n';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');
final RegExp _objectKey = RegExp(r'^packs/sha256/[0-9a-f]{64}$');

const Set<String> _unsignedKeys = <String>{
  'alg',
  'manifestVersion',
  'issuedAt',
  'expiresAt',
  'minManifestVersion',
  'entries',
};

const Set<String> _entryKeys = <String>{
  'packHash',
  'objectKey',
  'length',
  'maxScore',
  'stationContinent',
  'variantNonce',
};

/// Supported manifest algorithm identifiers (Protocol v1 §8).
const Set<String> kManifestAlgorithms = <String>{'Ed25519', 'ECDSA-P256'};

/// Encodes [bytes] as unpadded base64url.
String encodeBase64UrlNoPad(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// Decodes unpadded base64url, returning null on malformed input.
Uint8List? decodeBase64UrlNoPad(String text) {
  if (text.isEmpty || text.contains('=')) {
    return null;
  }
  final remainder = text.length % 4;
  if (remainder == 1) {
    return null;
  }
  final padded = remainder == 0 ? text : text + '=' * (4 - remainder);
  try {
    return Uint8List.fromList(base64Url.decode(padded));
  } on FormatException {
    return null;
  }
}

/// Returns the unsigned manifest map (drops signature fields) after strict
/// structural validation.
Map<String, Object?> unsignedManifestPart(Map<String, Object?> manifest) {
  final unsigned = <String, Object?>{};
  for (final entry in manifest.entries) {
    if (entry.key == 'signature' || entry.key == 'signatureBase64Url') {
      continue;
    }
    unsigned[entry.key] = entry.value;
  }
  return _canonicalManifestMap(unsigned);
}

/// Canonical signing bytes: `ASCII("lb:v1:manifest\n") || LBC1(unsignedMap)`.
///
/// The unsigned manifest must contain exactly `alg`, `manifestVersion`,
/// `issuedAt`, `expiresAt`, `minManifestVersion` and `entries`; entries must be
/// sorted ascending by `packHash` with unique values.
Uint8List canonicalManifestBytes(Map<String, Object?> unsignedManifest) {
  final canonical = _canonicalManifestMap(unsignedManifest);
  return Uint8List.fromList(<int>[
    ...ascii.encode(_manifestDomain),
    ...lbc1Encode(canonical),
  ]);
}

Map<String, Object?> _canonicalManifestMap(Map<String, Object?> raw) {
  final map = asJsonMap(raw, 'manifest');
  requireExactKeys(map, _unsignedKeys, 'manifest');
  final alg = requireJsonString(map['alg'], 'manifest.alg');
  if (!kManifestAlgorithms.contains(alg)) {
    throw FormatException('unsupported manifest alg: $alg');
  }
  final manifestVersion = requireJsonInt(
    map['manifestVersion'],
    'manifest.manifestVersion',
  );
  final issuedAt = requireJsonInt(map['issuedAt'], 'manifest.issuedAt');
  final expiresAt = requireJsonInt(map['expiresAt'], 'manifest.expiresAt');
  final minManifestVersion = requireJsonInt(
    map['minManifestVersion'],
    'manifest.minManifestVersion',
  );
  if (manifestVersion < 1) {
    throw const FormatException('manifest.manifestVersion must be >= 1');
  }
  if (minManifestVersion < 1 || minManifestVersion > manifestVersion) {
    throw const FormatException(
      'manifest.minManifestVersion must be between 1 and manifestVersion',
    );
  }
  if (issuedAt < 0 || expiresAt <= issuedAt) {
    throw const FormatException(
      'manifest.expiresAt must be greater than issuedAt',
    );
  }
  final entriesRaw = asJsonList(map['entries'], 'manifest.entries');
  final entries = <Object?>[];
  String? previousPackHash;
  for (var index = 0; index < entriesRaw.length; index++) {
    final entry = _canonicalEntry(entriesRaw[index], index);
    final packHash = entry['packHash']! as String;
    if (previousPackHash != null && previousPackHash.compareTo(packHash) >= 0) {
      throw FormatException(
        'manifest entries must be sorted by packHash with unique values '
        '(index $index)',
      );
    }
    previousPackHash = packHash;
    entries.add(entry);
  }
  return <String, Object?>{
    'alg': alg,
    'manifestVersion': manifestVersion,
    'issuedAt': issuedAt,
    'expiresAt': expiresAt,
    'minManifestVersion': minManifestVersion,
    'entries': entries,
  };
}

Map<String, Object?> _canonicalEntry(Object? raw, int index) {
  final label = 'manifest.entries[$index]';
  final entry = asJsonMap(raw, label);
  requireExactKeys(entry, _entryKeys, label);
  final packHash = requireJsonString(entry['packHash'], '$label.packHash');
  checkPattern(packHash, _hex64, '$label.packHash');
  final objectKey = requireJsonString(entry['objectKey'], '$label.objectKey');
  checkPattern(objectKey, _objectKey, '$label.objectKey');
  final length = requireJsonInt(entry['length'], '$label.length');
  final maxScore = requireJsonInt(entry['maxScore'], '$label.maxScore');
  final stationContinent = requireJsonString(
    entry['stationContinent'],
    '$label.stationContinent',
  );
  if (!isSupportedContinent(stationContinent)) {
    throw FormatException('$label.stationContinent is invalid');
  }
  final variantNonce = requireJsonString(
    entry['variantNonce'],
    '$label.variantNonce',
  );
  checkPattern(variantNonce, _hex32, '$label.variantNonce');
  if (length < 1 || maxScore < 0) {
    throw FormatException('$label length/maxScore out of range');
  }
  return <String, Object?>{
    'packHash': packHash,
    'objectKey': objectKey,
    'length': length,
    'maxScore': maxScore,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
  };
}

bool isSupportedContinent(String value) => kContinentCodes.contains(value);

/// Signs [manifestBytes] with a 32-byte Ed25519 [seed].
Future<Uint8List> signManifestBytes(
  Uint8List manifestBytes,
  Uint8List seed,
) async {
  if (seed.length != 32) {
    throw ArgumentError.value(seed.length, 'seed', 'must be 32 bytes');
  }
  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final signature = await algorithm.sign(manifestBytes, keyPair: keyPair);
  return Uint8List.fromList(signature.bytes);
}

/// Derives the raw 32-byte Ed25519 public key from a 32-byte [seed].
Future<Uint8List> ed25519PublicKeyFromSeed(Uint8List seed) async {
  if (seed.length != 32) {
    throw ArgumentError.value(seed.length, 'seed', 'must be 32 bytes');
  }
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  return Uint8List.fromList(publicKey.bytes);
}

/// Verifies a raw Ed25519 signature over [message].
Future<bool> verifyManifestBytes({
  required Uint8List message,
  required Uint8List signature,
  required Uint8List publicKey,
}) async {
  if (signature.length != 64 || publicKey.length != 32) {
    return false;
  }
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  } on Object {
    return false;
  }
}

/// Verifies a signed manifest document (`signature` or `signatureBase64Url`
/// field) against a raw 32-byte Ed25519 public key encoded as base64url.
///
/// Returns false for malformed manifests, keys, signatures or any tamper.
Future<bool> verifyManifestSignature({
  required Map<String, Object?> manifest,
  required String publicKeyBase64Url,
}) async {
  final signatureText = _signatureFrom(manifest);
  if (signatureText == null) {
    return false;
  }
  final publicKey = decodeBase64UrlNoPad(publicKeyBase64Url);
  final signature = decodeBase64UrlNoPad(signatureText);
  if (publicKey == null || signature == null) {
    return false;
  }
  if (publicKey.length != 32 || signature.length != 64) {
    return false;
  }
  final alg = manifest['alg'];
  if (alg != null && alg != 'Ed25519') {
    return false;
  }
  final Uint8List message;
  try {
    message = canonicalManifestBytes(unsignedManifestPart(manifest));
  } on FormatException {
    return false;
  }
  return await verifyManifestBytes(
    message: message,
    signature: signature,
    publicKey: publicKey,
  );
}

String? _signatureFrom(Map<String, Object?> manifest) {
  final signature = manifest['signature'] ?? manifest['signatureBase64Url'];
  return signature is String ? signature : null;
}
