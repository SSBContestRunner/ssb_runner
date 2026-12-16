/// One compiled-in Ed25519 public key trusted for update manifests.
class TrustedUpdateKey {
  const new({required this.keyId, required this.publicKeyBase64});

  final String keyId;

  /// Standard Base64 encoding of the raw 32-byte Ed25519 public key.
  final String publicKeyBase64;
}

/// Production trust anchors shipped with the app.
///
/// Rotation: publish an intermediate build that trusts both the old and the
/// new key, then switch signing to the new key id.
const List<TrustedUpdateKey> trustedUpdateKeys = [
  TrustedUpdateKey(
    keyId: 'ssb-update-2026',
    publicKeyBase64: 'hUJgg8w/NoQQgvEvtlYZmBT1HUJzdeIpCgYJIJ2adss=',
  ),
];
