import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ssb_runner/update/update_constants.dart';
import 'package:ssb_runner/update/update_discovery.dart';
import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_fetcher.dart';
import 'package:ssb_runner/update/update_manifest.dart';
import 'package:ssb_runner/update/update_manifest_parser.dart';
import 'package:ssb_runner/update/update_source_config.dart';
import 'package:ssb_runner/update/update_transport.dart';
import 'package:ssb_runner/update/update_urls.dart';

/// One verified manifest and the exact bytes that were signed.
class UpdateCandidate {
  const new({
    required this.manifest,
    required this.manifestBytes,
    required this.manifestSha256,
    required this.signatureBytes,
  });

  final UpdateManifest manifest;
  final List<int> manifestBytes;
  final String manifestSha256;
  final List<int> signatureBytes;
}

/// Outcome of a bounded release check.
class UpdateCheckResult {
  const new({required this.candidates, required this.complete, this.failure});

  /// Verified manifests sorted newest first by build number.
  final List<UpdateCandidate> candidates;

  /// False when discovery or a candidate fetch was incomplete.
  final bool complete;

  /// Set for integrity/conflict failures that must stop automatic updates.
  final UpdateFailure? failure;
}

/// Fetches manifests for discovered tags and verifies their signatures.
class UpdateChecker {
  const new({required this.transport, required this.config});

  final UpdateTransport transport;
  final UpdateSourceConfig config;

  Future<UpdateCheckResult> check() async {
    final fetcher = UpdateFetcher(transport: transport, config: config);
    final discovered = await ReleaseDiscoverer(fetcher: fetcher).discover();
    if (discovered.tags.isEmpty) {
      return UpdateCheckResult(
        candidates: const [],
        complete: discovered.complete,
        failure: discovered.complete ? null : UpdateFailure.offline,
      );
    }
    final verified = <UpdateCandidate>[];
    var complete = discovered.complete;
    for (final tag in _candidateWindow(discovered)) {
      final result = await _checkTag(fetcher, tag);
      if (result.failure == UpdateFailure.signature) {
        return const UpdateCheckResult(
          candidates: [],
          complete: false,
          failure: UpdateFailure.signature,
        );
      }
      if (result.candidate != null) {
        verified.add(result.candidate!);
      } else if (result.incomplete) {
        complete = false;
      }
    }
    verified.sort(
      (a, b) => b.manifest.buildNumber.compareTo(a.manifest.buildNumber),
    );
    return UpdateCheckResult(candidates: verified, complete: complete);
  }

  List<String> _candidateWindow(DiscoveredTags discovered) {
    final window = discovered.tags.take(config.limits.maxCandidates).toList();
    final latest = discovered.latestStableTag;
    if (latest != null && discovered.tags.contains(latest)) {
      if (!window.contains(latest)) {
        window.add(latest);
      }
    }
    return window;
  }

  Future<_TagOutcome> _checkTag(UpdateFetcher fetcher, String tag) async {
    final fetched = await _fetchPair(fetcher, tag);
    if (fetched.kind == _FetchKind.absent) {
      return const _TagOutcome.absent();
    }
    if (fetched.kind == _FetchKind.incomplete) {
      return const _TagOutcome.incomplete();
    }
    final first = await _verifyBytes(
      tag,
      fetched.manifest!,
      fetched.signature!,
    );
    if (first.kind != _FetchKind.integrity) {
      return first;
    }
    // Signature or format mismatch: re-fetch from the official source once.
    final official = await _fetchPair(fetcher, tag);
    if (official.kind != _FetchKind.ok) {
      return const _TagOutcome.integrity();
    }
    return await _verifyBytes(tag, official.manifest!, official.signature!);
  }

  Future<_FetchedPair> _fetchPair(UpdateFetcher fetcher, String tag) async {
    try {
      final manifest = await fetcher.getBody(
        updateManifestUri(tag),
        maxBytes: updateMaxManifestBytes,
        timeout: config.limits.manifestTimeout,
      );
      final signature = await fetcher.getBody(
        updateSignatureUri(tag),
        maxBytes: updateMaxSignatureBytes,
        timeout: config.limits.manifestTimeout,
      );
      return _FetchedPair.ok(manifest, signature);
    } on UpdateException catch (error) {
      if (error.failure == UpdateFailure.unsupported) {
        return const _FetchedPair.absent();
      }
      return const _FetchedPair.incomplete();
    }
  }

  Future<_TagOutcome> _verifyBytes(
    String tag,
    Uint8List manifestBytes,
    Uint8List signatureBytes,
  ) async {
    final UpdateManifest manifest;
    try {
      manifest = parseUpdateManifest(manifestBytes);
    } on FormatException {
      return const _TagOutcome.integrity();
    }
    if (manifest.tag != tag) {
      return const _TagOutcome.integrity();
    }
    final valid = await verifyUpdateManifestSignature(
      manifestBytes: manifestBytes,
      signatureBytes: signatureBytes,
      expectedKeyId: manifest.keyId,
      trustedKeys: config.trustedKeys,
    );
    final rawSignature = decodeUpdateSignatureFile(signatureBytes);
    if (!valid || rawSignature == null) {
      return const _TagOutcome.integrity();
    }
    return _TagOutcome.ok(
      UpdateCandidate(
        manifest: manifest,
        manifestBytes: manifestBytes,
        manifestSha256: sha256.convert(manifestBytes).toString(),
        signatureBytes: rawSignature,
      ),
    );
  }
}

enum _FetchKind { ok, absent, incomplete, integrity }

class _FetchedPair {
  const new ok(this.manifest, this.signature) : kind = _FetchKind.ok;
  const new absent()
    : kind = _FetchKind.absent,
      manifest = null,
      signature = null;
  const new incomplete()
    : kind = _FetchKind.incomplete,
      manifest = null,
      signature = null;

  final _FetchKind kind;
  final Uint8List? manifest;
  final Uint8List? signature;
}

class _TagOutcome {
  const new ok(this.candidate) : kind = _FetchKind.ok, incomplete = false;
  const new absent()
    : kind = _FetchKind.absent,
      candidate = null,
      incomplete = false;
  const new incomplete()
    : kind = _FetchKind.incomplete,
      candidate = null,
      incomplete = true;
  const new integrity()
    : kind = _FetchKind.integrity,
      candidate = null,
      incomplete = false;

  final _FetchKind kind;
  final UpdateCandidate? candidate;
  final bool incomplete;

  UpdateFailure? get failure =>
      kind == _FetchKind.integrity ? UpdateFailure.signature : null;
}
