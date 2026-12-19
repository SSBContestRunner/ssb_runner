import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_runtime_ports.dart';

const String _contentLatencyAssetPath =
    'fixtures/leaderboard/content/content_latency_v1.json';

/// Loads the bundled, versioned content latency manifest lazily.
///
/// The manifest is a Flutter asset declared in `pubspec.yaml`; reading it only
/// happens when the first ranked ticket arrives, never during first-frame
/// boot, so the cold-start budget is unaffected.
class LeaderboardAssetLatencyLoader implements LeaderboardLatencyLoader {
  new({Future<String> Function(String key)? readAsset})
    : _readAsset = readAsset ?? rootBundle.loadString;

  final Future<String> Function(String key) _readAsset;

  @override
  Future<ContentLatencyManifest> load() async {
    final raw = await _readAsset(_contentLatencyAssetPath);
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'content latency manifest must be a JSON object',
      );
    }
    return ContentLatencyManifest.fromJson(decoded);
  }
}
