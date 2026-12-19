import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/src/mp3_duration.dart';
import 'package:ssb_leaderboard_packs/src/repo_paths.dart';

/// Repository-relative location of the generated compact latency manifest.
const String kContentLatencyRelativePath =
    'fixtures/leaderboard/content/content_latency_v1.json';

/// Accent directories shipped under `assets/voice/**`.
const List<String> kContentLatencyAllowedAccents = <String>[
  'CN',
  'Global',
  'IN',
  'JP',
  'RU',
  'UK',
  'US',
];

/// Playback speeds a client may select; the infimum uses
/// [kContentLatencyMaxSpeed]. The app currently exposes no playback-speed
/// setting, so the documented allowed set is `[1.0, 1.3]`.
const List<double> kContentLatencyAllowedSpeeds = <double>[1, 1.3];
const double kContentLatencyMaxSpeed = 1.3;

/// Deterministic floors added after summing the clip infimums.
///
/// `minAnswerMs = clips + answerFloorMs` models the minimum human reaction and
/// typing time before a full answer can be submitted. `minServeMs = clips +
/// serveFloorMs` adds the transition/sign-off margin before the next question
/// may be served. `serveFloorMs > answerFloorMs` guarantees
/// `0 <= minAnswerMs < minServeMs` for every question.
const int kContentAnswerFloorMs = 1600;
const int kContentServeFloorMs = 2000;

/// CQ-WPX reads a serial padded to three digits over the air.
const Map<String, int> kContentExchangeAudioWidths = <String, int>{'CQ-WPX': 3};

class _ClipFile {
  const new({
    required this.relativePath,
    required this.accent,
    required this.sha256,
    required this.durationUs,
  });

  final String relativePath;
  final String accent;
  final String sha256;
  final int durationUs;
}

/// Builds the compact content latency manifest from `assets/voice/**` MP3
/// bytes. Never decodes audio: durations come from MPEG frame headers only.
ContentLatencyManifest buildContentLatencyManifest(String repoRoot) {
  final voiceRoot = Directory(p.join(repoRoot, 'assets', 'voice'));
  if (!voiceRoot.existsSync()) {
    throw StateError('Voice assets not found: ${voiceRoot.path}');
  }
  final files = <File>[];
  for (final entity in voiceRoot.listSync(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File && entity.path.toLowerCase().endsWith('.mp3')) {
      files.add(entity);
    }
  }
  files.sort(
    (a, b) => relativePosixPath(
      repoRoot,
      a.path,
    ).compareTo(relativePosixPath(repoRoot, b.path)),
  );
  final clips = <String, _ClipFile>{};
  for (final file in files) {
    final relative = p.posix.joinAll(
      p.split(p.relative(file.path, from: p.join(repoRoot, 'assets', 'voice'))),
    );
    final parts = relative.split('/');
    if (parts.length < 3) {
      throw FormatException('Unexpected voice asset path: $relative');
    }
    final bytes = file.readAsBytesSync();
    final info = parseMp3(bytes);
    clips[relative] = _ClipFile(
      relativePath: relative,
      accent: parts.first,
      sha256: sha256.convert(bytes).toString(),
      durationUs: info.durationUs,
    );
  }
  if (clips.isEmpty) {
    throw StateError('No MP3 clips found under ${voiceRoot.path}');
  }
  final segments = _segmentsFromClips(clips);
  return ContentLatencyManifest(
    contentVersion: kContentVersion,
    allowedAccents: kContentLatencyAllowedAccents,
    allowedSpeeds: kContentLatencyAllowedSpeeds,
    maxSpeed: kContentLatencyMaxSpeed,
    sourceAssets: _sourceAssets(clips),
    segments: segments,
    formula: const ContentLatencyFormula(
      answerFloorMs: kContentAnswerFloorMs,
      serveFloorMs: kContentServeFloorMs,
      exchangeAudioWidths: kContentExchangeAudioWidths,
    ),
  );
}

Map<String, int> _segmentsFromClips(Map<String, _ClipFile> clips) {
  final segments = <String, int>{};
  for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) {
    final candidates = <String>[
      for (final accent in kContentLatencyAllowedAccents) ...<String>[
        '$accent/ICAO/$letter.mp3',
        '$accent/Location/$letter.mp3',
        '$accent/Alphabet/$letter.mp3',
      ],
    ];
    segments[letter] = _infimumMs(clips, candidates, 'letter $letter');
  }
  for (final digit in '0123456789'.split('')) {
    final candidates = <String>[
      for (final accent in kContentLatencyAllowedAccents)
        '$accent/Number/$digit.mp3',
    ];
    segments[digit] = _infimumMs(clips, candidates, 'digit $digit');
  }
  final slashCandidates = <String>[
    for (final accent in kContentLatencyAllowedAccents)
      '$accent/Common/PORTABLE.mp3',
  ];
  segments['/'] = _infimumMs(clips, slashCandidates, 'slash clip');
  return segments;
}

int _infimumMs(
  Map<String, _ClipFile> clips,
  List<String> candidates,
  String label,
) {
  var best = -1;
  for (final path in candidates) {
    final clip = clips[path];
    if (clip == null) {
      continue;
    }
    final adjustedMs = _adjustedMs(clip.durationUs);
    if (best < 0 || adjustedMs < best) {
      best = adjustedMs;
    }
  }
  if (best < 0) {
    throw StateError('No candidate clip found for $label');
  }
  return best;
}

/// Infimum clip duration in integer milliseconds at the maximum allowed speed.
///
/// `1.3 = 13 / 10`; integer floor keeps the value a safe lower bound.
int _adjustedMs(int durationUs) => (durationUs * 10) ~/ 13 ~/ 1000;

ContentSourceAssets _sourceAssets(Map<String, _ClipFile> clips) {
  final sorted = clips.values.toList()
    ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
  final overall = sorted
      .map((clip) => '${clip.relativePath}:${clip.sha256}\n')
      .join();
  final byAccent = <String, String>{};
  for (final accent in kContentLatencyAllowedAccents) {
    final accentLines = sorted
        .where((clip) => clip.accent == accent)
        .map((clip) => '${clip.relativePath}:${clip.sha256}\n')
        .join();
    if (accentLines.isEmpty) {
      throw StateError('Voice accent directory is empty: $accent');
    }
    byAccent[accent] = sha256.convert(utf8.encode(accentLines)).toString();
  }
  return ContentSourceAssets(
    digest: sha256.convert(utf8.encode(overall)).toString(),
    fileCount: sorted.length,
    byAccent: byAccent,
  );
}

/// Deterministic pretty JSON bytes for [manifest].
String encodeContentLatencyManifest(ContentLatencyManifest manifest) {
  const encoder = JsonEncoder.withIndent('  ');
  return '${encoder.convert(manifest.toJson())}\n';
}

/// SHA-256 of [encodeContentLatencyManifest] output.
String contentLatencyManifestSha256(ContentLatencyManifest manifest) => sha256
    .convert(utf8.encode(encodeContentLatencyManifest(manifest)))
    .toString();

/// Writes the manifest JSON to [outputPath] and returns the written file.
File writeContentLatencyManifest(
  ContentLatencyManifest manifest,
  String outputPath,
) {
  final file = File(outputPath);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(encodeContentLatencyManifest(manifest), flush: true);
  return file;
}

/// Helper kept for callers that already hold MP3 bytes (tests).
Mp3Info parseMp3Bytes(Uint8List bytes) => parseMp3(bytes);
