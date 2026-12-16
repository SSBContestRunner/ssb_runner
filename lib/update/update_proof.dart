/// Persisted manifest bytes and detached signature of a verified candidate.
class CachedProof {
  const new({
    required this.manifestBase64,
    required this.signatureBase64,
    required this.manifestSha256,
  });

  final String manifestBase64;
  final String signatureBase64;
  final String manifestSha256;

  Map<String, Object?> toJson() => {
    'manifest': manifestBase64,
    'signature': signatureBase64,
    'manifestSha256': manifestSha256,
  };

  static CachedProof? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final manifest = raw['manifest'];
    final signature = raw['signature'];
    final digest = raw['manifestSha256'];
    if (manifest is! String || signature is! String || digest is! String) {
      return null;
    }
    return CachedProof(
      manifestBase64: manifest,
      signatureBase64: signature,
      manifestSha256: digest,
    );
  }
}

/// Highest build and manifest digest verified for one channel.
class VerifiedChannelState {
  const new({required this.highestBuild, required this.proof});

  final int highestBuild;
  final CachedProof proof;

  Map<String, Object?> toJson() => {
    'highestBuild': highestBuild,
    ...proof.toJson(),
  };

  static VerifiedChannelState? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final build = raw['highestBuild'];
    final proof = CachedProof.fromJson(raw);
    if (build is! int || build <= 0 || proof == null) {
      return null;
    }
    return VerifiedChannelState(highestBuild: build, proof: proof);
  }
}
