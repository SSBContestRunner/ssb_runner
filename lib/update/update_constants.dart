/// Repository and size limits shared by the update client and tooling.
const String updateRepository = 'SSBContestRunner/ssb_runner';

/// Upper bound for a signed manifest body (64 KiB).
const int updateMaxManifestBytes = 64 * 1024;

/// Upper bound for a detached Ed25519 signature file (128 bytes).
const int updateMaxSignatureBytes = 128;

/// Upper bound for an Atom or REST discovery response.
const int updateMaxDiscoveryBytes = 256 * 1024;
