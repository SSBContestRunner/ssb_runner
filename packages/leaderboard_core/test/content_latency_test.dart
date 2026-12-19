import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

Map<String, Object?> _manifestJson({
  int answerFloorMs = 1600,
  int serveFloorMs = 2000,
  Map<String, int>? segments,
}) {
  final fullSegments = <String, int>{
    for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) letter: 300,
    for (final digit in '0123456789'.split('')) digit: 250,
    '/': 350,
    ...?segments,
  };
  return <String, Object?>{
    'format': kContentLatencyFormat,
    'contentVersion': '2026-12-15.v1',
    'unit': 'ms',
    'allowedAccents': <Object?>['Global', 'US'],
    'allowedSpeeds': <Object?>[1, 1.3],
    'maxSpeed': 1.3,
    'sourceAssets': <String, Object?>{
      'digest': 'a' * 64,
      'fileCount': 2,
      'byAccent': <String, Object?>{'Global': 'b' * 64, 'US': 'c' * 64},
    },
    'segments': fullSegments,
    'formula': <String, Object?>{
      'answerFloorMs': answerFloorMs,
      'serveFloorMs': serveFloorMs,
      'exchangeAudioWidths': <String, Object?>{'CQ-WPX': 3},
    },
  };
}

void main() {
  group('ContentLatencyManifest', () {
    test('round-trips JSON and resolves the documented formula', () {
      final manifest = ContentLatencyManifest.fromJson(
        _manifestJson(segments: const <String, int>{'A': 333, '1': 200}),
      );
      expect(manifest.format, kContentLatencyFormat);
      expect(
        manifest.toJson(),
        _manifestJson(segments: const <String, int>{'A': 333, '1': 200}),
      );

      final resolution = manifest.resolve(callsign: 'ja1abc', exchange: '7');
      // JA1ABC = J 300 + A 333 + 1 200 + A 333 + B 300 + C 300 = 1766.
      // Exchange 7 is read with width 3 -> "007" = 250 + 250 + 250 = 750.
      expect(resolution.callsignAudioMs, 1766);
      expect(resolution.exchangeAudioMs, 750);
      expect(resolution.minAnswerMs, 1766 + 750 + 1600);
      expect(resolution.minServeMs, 1766 + 750 + 2000);
      expect(resolution.minAnswerMs, lessThan(resolution.minServeMs));
      expect(
        manifest.minAnswerMs(callsign: 'JA1ABC', exchange: '7'),
        resolution.minAnswerMs,
      );
      expect(
        manifest.minServeMs(callsign: 'JA1ABC', exchange: '7'),
        resolution.minServeMs,
      );
    });

    test('long exchanges are not truncated', () {
      final manifest = ContentLatencyManifest.fromJson(_manifestJson());
      final resolution = manifest.resolve(callsign: 'W1A', exchange: '1234');
      // 4 digits -> 4 * 250.
      expect(resolution.exchangeAudioMs, 1000);
      final short = manifest.resolve(callsign: 'W1A', exchange: '1');
      expect(short.exchangeAudioMs, 750);
      final zero = manifest.resolve(callsign: 'W1A', exchange: '0');
      expect(zero.exchangeAudioMs, 750);
      final long = manifest.resolve(callsign: 'W1A', exchange: '123456');
      expect(long.exchangeAudioMs, 1500);
    });

    test('slash token is counted', () {
      final manifest = ContentLatencyManifest.fromJson(
        _manifestJson(segments: const <String, int>{'/': 444}),
      );
      final withoutSlash = manifest.resolve(callsign: 'W1AW', exchange: '1');
      final withSlash = manifest.resolve(callsign: 'W1AW/P', exchange: '1');
      expect(
        withSlash.callsignAudioMs - withoutSlash.callsignAudioMs,
        444 + 300,
      );
    });

    test('rejects invalid inputs and manifest shapes', () {
      final manifest = ContentLatencyManifest.fromJson(_manifestJson());
      expect(
        () => manifest.resolve(callsign: 'bad!', exchange: '1'),
        throwsFormatException,
      );
      expect(
        () => manifest.resolve(callsign: 'W1AW', exchange: 'abc'),
        throwsFormatException,
      );
      expect(
        () => manifest.resolve(
          callsign: 'W1AW',
          exchange: '1',
          contestId: 'OTHER',
        ),
        throwsFormatException,
      );

      final unknownContest = _manifestJson();
      (unknownContest['formula']!
          as Map<String, Object?>)['exchangeAudioWidths'] = <String, Object?>{
        'OTHER': 3,
      };
      expect(
        () => ContentLatencyManifest.fromJson(unknownContest),
        throwsFormatException,
      );

      final missingSegment = _manifestJson();
      (missingSegment['segments']! as Map<String, Object?>).remove('A');
      expect(
        () => ContentLatencyManifest.fromJson(missingSegment),
        throwsFormatException,
      );

      final badFloors = _manifestJson(answerFloorMs: 2000, serveFloorMs: 1600);
      expect(
        () => ContentLatencyManifest.fromJson(badFloors),
        throwsFormatException,
      );

      final negativeSegment = _manifestJson(
        segments: const <String, int>{'A': -1},
      );
      expect(
        () => ContentLatencyManifest.fromJson(negativeSegment),
        throwsFormatException,
      );

      final badSpeed = _manifestJson();
      badSpeed['allowedSpeeds'] = <Object?>[0.5, 1.3];
      badSpeed['maxSpeed'] = 1.3;
      final goodSpeed = ContentLatencyManifest.fromJson(badSpeed);
      expect(goodSpeed.maxSpeed, 1.3);
      badSpeed['maxSpeed'] = 2.0;
      expect(
        () => ContentLatencyManifest.fromJson(badSpeed),
        throwsFormatException,
      );

      final badFormat = _manifestJson()..['format'] = 'lb.content_latency.v2';
      expect(
        () => ContentLatencyManifest.fromJson(badFormat),
        throwsFormatException,
      );
    });

    test('adapter matches the LatencyResolver callback contract', () {
      final manifest = ContentLatencyManifest.fromJson(_manifestJson());
      final resolver = contentLatencyResolver(manifest);
      final result = resolver(
        callsign: 'JA1ABC',
        exchange: '001',
        contestId: kContestId,
      );
      expect(
        result.minAnswerMs,
        manifest.minAnswerMs(callsign: 'JA1ABC', exchange: '001'),
      );
      expect(
        result.minServeMs,
        manifest.minServeMs(callsign: 'JA1ABC', exchange: '001'),
      );
    });
  });
}
