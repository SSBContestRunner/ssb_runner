import 'dart:convert';

import 'package:ssb_runner/update/github_release_parsers.dart';
import 'package:ssb_runner/update/update_constants.dart';
import 'package:ssb_runner/update/update_fetcher.dart';
import 'package:ssb_runner/update/update_source_config.dart';
import 'package:ssb_runner/update/update_urls.dart';
import 'package:ssb_runner/update/update_version.dart';

/// Candidate tags from the discovery stage.
class DiscoveredTags {
  const new({required this.tags, required this.complete, this.latestStableTag});

  final List<String> tags;

  /// False when a discovery source failed or was only partially read.
  final bool complete;

  /// Tag returned by GitHub `/releases/latest`, merged outside the window.
  final String? latestStableTag;
}

UpdateLimits _limitsOf(UpdateSourceConfig config) => config.limits;

/// Discovers candidate tags from Atom, `/releases/latest` and the REST list.
class ReleaseDiscoverer {
  const new({required this.fetcher});

  final UpdateFetcher fetcher;

  /// Prefers Atom plus the latest stable release; falls back to the REST
  /// releases list when Atom fails or yields fewer than two candidates.
  Future<DiscoveredTags> discover() async {
    final raw = <String>[];
    var complete = true;
    final timeout = _limitsOf(fetcher.config).metadataTimeout;
    final atom = await _atomTags(timeout);
    if (atom == null) {
      complete = false;
    } else {
      raw.addAll(atom);
    }
    final latest = await _latestTag(timeout);
    if (latest != null) {
      raw.add(latest);
    } else if (atom == null) {
      complete = false;
    }
    if (atom == null || raw.length < 2) {
      final rest = await _restTags(timeout);
      if (rest == null) {
        complete = false;
      } else {
        raw.addAll(rest);
      }
    }
    return DiscoveredTags(
      tags: orderCandidateTags(raw),
      complete: complete,
      latestStableTag: latest,
    );
  }

  Future<List<String>?> _atomTags(Duration timeout) async {
    try {
      final bytes = await fetcher.getBody(
        updateReleasesAtomUri(),
        maxBytes: updateMaxDiscoveryBytes,
        timeout: timeout,
      );
      return parseAtomTags(utf8.decode(bytes));
    } on Object {
      return null;
    }
  }

  Future<String?> _latestTag(Duration timeout) async {
    try {
      final bytes = await fetcher.getBody(
        updateLatestReleaseApiUri(),
        maxBytes: updateMaxDiscoveryBytes,
        timeout: timeout,
      );
      return parseLatestReleasePayload(decodeUpdateJson(bytes));
    } on Object {
      return null;
    }
  }

  Future<List<String>?> _restTags(Duration timeout) async {
    try {
      final bytes = await fetcher.getBody(
        updateReleasesApiUri(),
        maxBytes: updateMaxDiscoveryBytes,
        timeout: timeout,
      );
      return parseReleasesPayload(decodeUpdateJson(bytes));
    } on Object {
      return null;
    }
  }
}

/// Keeps valid new-format tags, dedupes them, and orders newest first.
List<String> orderCandidateTags(Iterable<String> rawTags) {
  final seen = <String>{};
  final parsed = <({String tag, ReleaseVersion version})>[];
  for (final raw in rawTags) {
    final tag = raw.trim();
    if (!seen.add(tag)) {
      continue;
    }
    final version = parseReleaseTag(tag);
    if (version == null) {
      continue;
    }
    parsed.add((tag: tag, version: version));
  }
  parsed.sort((a, b) => b.version.compareTo(a.version));
  return [for (final item in parsed) item.tag];
}
