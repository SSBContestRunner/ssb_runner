import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:ssb_runner/update/trusted_keys.dart';
import 'package:ssb_runner/update/update_channel.dart';
import 'package:ssb_runner/update/update_checker.dart';
import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_manifest_parser.dart';
import 'package:ssb_runner/update/update_proof.dart';
import 'package:ssb_runner/update/update_version.dart';

/// Result category of selecting one candidate for the current channel.
enum UpdateSelectionStatus {
  available,
  upToDate,
  skipped,
  unsupported,
  incomplete,
  noSignedRelease,
  conflict,
  integrityFailed,
}

/// Installed version facts read from build metadata.
class InstalledRelease {
  const new({required this.version, required this.buildNumber});

  final ReleaseVersion? version;
  final int? buildNumber;
}

/// Inputs that determine whether a verified candidate is applicable.
class UpdateSelectionContext {
  const new({
    required this.channel,
    required this.installed,
    this.skippedTag,
    this.verified,
  });

  final UpdateChannel channel;
  final InstalledRelease installed;
  final String? skippedTag;
  final VerifiedChannelState? verified;
}

/// Outcome of candidate selection.
class UpdateSelection {
  const new({required this.status, this.candidate, this.channel, this.error});

  final UpdateSelectionStatus status;
  final UpdateCandidate? candidate;
  final UpdateChannel? channel;
  final UpdateFailure? error;

  bool get canDownload =>
      status == UpdateSelectionStatus.available && candidate != null;
}

/// Filters verified candidates by channel, ledger and installed build.
UpdateSelection selectUpdate(
  UpdateCheckResult result,
  UpdateSelectionContext context,
) {
  final rejected = _rejectedSelection(result, context);
  if (rejected != null) {
    return rejected;
  }
  return _selectFromComplete(result, context);
}

UpdateSelection? _rejectedSelection(
  UpdateCheckResult result,
  UpdateSelectionContext context,
) {
  if (result.failure == UpdateFailure.signature) {
    return const UpdateSelection(
      status: UpdateSelectionStatus.integrityFailed,
      error: UpdateFailure.signature,
    );
  }
  if (result.failure == UpdateFailure.conflict) {
    return const UpdateSelection(
      status: UpdateSelectionStatus.conflict,
      error: UpdateFailure.conflict,
    );
  }
  if (!_installedIsValid(context.installed)) {
    return const UpdateSelection(
      status: UpdateSelectionStatus.unsupported,
      error: UpdateFailure.unsupported,
    );
  }
  return null;
}

bool _installedIsValid(InstalledRelease installed) {
  final version = installed.version;
  final build = installed.buildNumber;
  return version != null && build != null && version.isValidBuildNumber(build);
}

UpdateSelection _selectFromComplete(
  UpdateCheckResult result,
  UpdateSelectionContext context,
) {
  if (!result.complete) {
    return const UpdateSelection(
      status: UpdateSelectionStatus.incomplete,
      error: UpdateFailure.offline,
    );
  }
  if (result.candidates.isEmpty) {
    return const UpdateSelection(status: UpdateSelectionStatus.noSignedRelease);
  }
  final eligible = _eligibleCandidates(result.candidates, context.channel);
  if (eligible.isEmpty) {
    return const UpdateSelection(status: UpdateSelectionStatus.upToDate);
  }
  return _selectEligible(eligible, context);
}

List<UpdateCandidate> _eligibleCandidates(
  List<UpdateCandidate> candidates,
  UpdateChannel channel,
) {
  final eligible = <UpdateCandidate>[];
  for (final candidate in candidates) {
    final tag = parseReleaseTag(candidate.manifest.tag);
    if (tag != null && channel.accepts(tag.kind)) {
      eligible.add(candidate);
    }
  }
  return eligible;
}

UpdateSelection _selectEligible(
  List<UpdateCandidate> eligible,
  UpdateSelectionContext context,
) {
  if (_hasConflict(eligible, context.verified)) {
    return const UpdateSelection(
      status: UpdateSelectionStatus.conflict,
      error: UpdateFailure.conflict,
    );
  }
  final best = _highestApplicable(
    eligible,
    context.verified,
    context.installed.buildNumber!,
  );
  if (best == null ||
      best.manifest.buildNumber <= context.installed.buildNumber!) {
    return const UpdateSelection(status: UpdateSelectionStatus.upToDate);
  }
  if (context.skippedTag == best.manifest.tag) {
    return UpdateSelection(
      status: UpdateSelectionStatus.skipped,
      candidate: best,
      channel: context.channel,
    );
  }
  return UpdateSelection(
    status: UpdateSelectionStatus.available,
    candidate: best,
    channel: context.channel,
  );
}

bool _hasConflict(
  List<UpdateCandidate> eligible,
  VerifiedChannelState? verified,
) {
  final digestsByBuild = <int, String>{};
  for (final candidate in eligible) {
    if (_conflictsWithWindow(candidate, digestsByBuild, verified)) {
      return true;
    }
  }
  return false;
}

bool _conflictsWithWindow(
  UpdateCandidate candidate,
  Map<int, String> digestsByBuild,
  VerifiedChannelState? verified,
) {
  final build = candidate.manifest.buildNumber;
  final known = digestsByBuild[build];
  digestsByBuild[build] = candidate.manifestSha256;
  if (known != null && known != candidate.manifestSha256) {
    return true;
  }
  if (verified == null || build != verified.highestBuild) {
    return false;
  }
  return candidate.manifestSha256 != verified.proof.manifestSha256;
}

UpdateCandidate? _highestApplicable(
  List<UpdateCandidate> eligible,
  VerifiedChannelState? verified,
  int installedBuild,
) {
  final floor = verified?.highestBuild ?? 0;
  UpdateCandidate? best;
  for (final candidate in eligible) {
    if (candidate.manifest.buildNumber < floor) {
      continue;
    }
    if (best == null ||
        candidate.manifest.buildNumber > best.manifest.buildNumber) {
      best = candidate;
    }
  }
  return best;
}

/// Records a verified candidate in the channel ledger when it advances.
VerifiedChannelState? advanceVerifiedState(
  VerifiedChannelState? current,
  UpdateCandidate candidate,
) {
  if (current != null &&
      candidate.manifest.buildNumber <= current.highestBuild) {
    return current;
  }
  return VerifiedChannelState(
    highestBuild: candidate.manifest.buildNumber,
    proof: CachedProof(
      manifestBase64: base64Encode(candidate.manifestBytes),
      signatureBase64: base64Encode(candidate.signatureBytes),
      manifestSha256: candidate.manifestSha256,
    ),
  );
}

/// Re-verifies cached manifest and signature bytes after a restart.
Future<UpdateCandidate?> restoreCachedCandidate({
  required CachedProof proof,
  required Iterable<TrustedUpdateKey> trustedKeys,
}) async {
  final decoded = _decodeProof(proof);
  if (decoded == null) {
    return null;
  }
  try {
    final manifest = parseUpdateManifest(decoded.manifest);
    final valid = await verifyUpdateManifestSignature(
      manifestBytes: decoded.manifest,
      signatureBytes: proof.signatureBase64.codeUnits,
      expectedKeyId: manifest.keyId,
      trustedKeys: trustedKeys,
    );
    if (!valid) {
      return null;
    }
    return UpdateCandidate(
      manifest: manifest,
      manifestBytes: decoded.manifest,
      manifestSha256: proof.manifestSha256,
      signatureBytes: decoded.signature,
    );
  } on FormatException {
    return null;
  }
}

({List<int> manifest, List<int> signature})? _decodeProof(CachedProof proof) {
  final List<int> manifest;
  final List<int> signature;
  try {
    manifest = base64Decode(proof.manifestBase64);
    signature = base64Decode(proof.signatureBase64);
  } on FormatException {
    return null;
  }
  if (sha256.convert(manifest).toString() != proof.manifestSha256) {
    return null;
  }
  return (manifest: manifest, signature: signature);
}
