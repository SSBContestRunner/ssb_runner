import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  group('MP3 duration parsing', () {
    test('parses a CBR voice clip deterministically', () {
      final bytes = File('${repoRoot()}/assets/voice/JP/ICAO/A.mp3')
          .readAsBytesSync();
      final info = parseMp3(bytes);
      expect(info.frameCount, 14);
      expect(info.sampleRate, 32000);
      expect(info.bitrateKbps, 40);
      expect(info.durationUs, 14 * 1152 * 1000000 ~/ 32000);
      expect(info.durationMs, 504);
      expect(info.isConstantBitrate, isTrue);
    });

    test('parses every shipped voice clip without exceptions', () {
      final root = Directory('${repoRoot()}/assets/voice');
      final files = root
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.mp3'))
          .toList();
      expect(files.length, 658);
      for (final file in files) {
        final info = parseMp3(file.readAsBytesSync());
        expect(info.frameCount, greaterThan(0), reason: file.path);
        expect(info.durationMs, inInclusiveRange(200, 2000), reason: file.path);
        expect(info.isConstantBitrate, isTrue, reason: file.path);
      }
    });

    test('rejects malformed bytes', () {
      expect(() => parseMp3(Uint8List(0)), throwsFormatException);
      expect(
        () => parseMp3(Uint8List.fromList(<int>[0, 1, 2, 3])),
        throwsFormatException,
      );
      final valid = File('${repoRoot()}/assets/voice/JP/ICAO/A.mp3')
          .readAsBytesSync();
      expect(
        () => parseMp3(Uint8List.sublistView(valid, 0, valid.length - 8)),
        throwsFormatException,
      );
      expect(
        () => parseMp3(Uint8List.fromList(<int>[...valid, 0])),
        throwsFormatException,
      );
      final truncatedId3 = Uint8List.fromList(<int>[
        0x49,
        0x44,
        0x33,
        4,
        0,
        0,
        0,
        0,
        0xFF,
      ]);
      expect(() => parseMp3(truncatedId3), throwsFormatException);
    });

    test('skips an ID3v1 trailer when present', () {
      final valid = File('${repoRoot()}/assets/voice/JP/ICAO/A.mp3')
          .readAsBytesSync();
      final trailer = Uint8List(128)..setRange(0, 3, ascii.encode('TAG'));
      final withTag = Uint8List.fromList(<int>[...valid, ...trailer]);
      expect(parseMp3(withTag).durationUs, parseMp3(valid).durationUs);
    });
  });

  group('content latency manifest', () {
    test('committed fixture matches a fresh deterministic build', () {
      final fresh = buildContentLatencyManifest(repoRoot());
      final committedPath = defaultContentLatencyPath(repoRoot());
      expect(File(committedPath).existsSync(), isTrue);
      final committed = File(committedPath).readAsStringSync();
      expect(committed, encodeContentLatencyManifest(fresh));
      final loaded = loadContentLatencyManifest(repoRoot());
      expect(loaded.toJson(), fresh.toJson());
      expect(loaded.contentVersion, kContentVersion);
      expect(loaded.sourceAssets.fileCount, 658);
      expect(loaded.sourceAssets.byAccent.keys, kContentLatencyAllowedAccents);
      expect(loaded.segments.length, 37);
      expect(loaded.formula.answerFloorMs, kContentAnswerFloorMs);
      expect(loaded.formula.serveFloorMs, kContentServeFloorMs);
      expect(
        loaded.formula.serveFloorMs,
        greaterThan(loaded.formula.answerFloorMs),
      );
    });

    test(
      'resolver satisfies minAnswer < minServe for real and edge callsigns',
      () {
        final manifest = fixtureManifest();
        final callsigns = <String>[
          'JA1ABC',
          'W1AW',
          'M0ABC',
          'JA1ABC/P',
          '5A1AA',
        ];
        for (final callsign in callsigns) {
          for (final exchange in <String>['1', '10', '999', '1000', '3000']) {
            final resolved = manifest.resolve(
              callsign: callsign,
              exchange: exchange,
            );
            expect(
              resolved.minAnswerMs,
              inInclusiveRange(0, resolved.minServeMs - 1),
            );
            expect(resolved.minServeMs, lessThanOrEqualTo(kMaxLatencyMs));
            expect(
              resolved.minServeMs - resolved.minAnswerMs,
              kContentServeFloorMs - kContentAnswerFloorMs,
            );
            expect(
              resolved.minAnswerMs,
              resolved.callsignAudioMs +
                  resolved.exchangeAudioMs +
                  kContentAnswerFloorMs,
            );
          }
        }
      },
    );

    test('exchanges shorter than three digits are zero padded', () {
      final manifest = fixtureManifest();
      final oneDigit = manifest.resolve(callsign: 'W1AW', exchange: '1');
      final threeDigits = manifest.resolve(callsign: 'W1AW', exchange: '001');
      expect(oneDigit.exchangeAudioMs, threeDigits.exchangeAudioMs);
      final fourDigits = manifest.resolve(callsign: 'W1AW', exchange: '1234');
      expect(
        fourDigits.exchangeAudioMs,
        greaterThan(threeDigits.exchangeAudioMs),
      );
    });

    test('manifest file digest is stable and loader rejects wrong version', () {
      final fixture = loadContentLatencyFixture(repoRoot());
      expect(fixture.fileSha256, hasLength(64));
      expect(
        () => loadContentLatencyManifest(
          repoRoot(),
          expectedContentVersion: '1999-01-01.v9',
        ),
        throwsFormatException,
      );
      expect(
        () => loadContentLatencyManifestFromFile(
          '${repoRoot()}/does_not_exist.json',
        ),
        throwsStateError,
      );
    });

    test('latency resolver adapter works with large and small exchanges', () {
      final manifest = fixtureManifest();
      final resolver = contentLatencyResolver(manifest);
      final result = resolver(
        callsign: 'ja1abc',
        exchange: '001',
        contestId: kContestId,
      );
      expect(result.minServeMs, greaterThan(result.minAnswerMs));
      final typed = manifest.resolve(callsign: 'JA1ABC', exchange: '001');
      expect(result.minServeMs, typed.minServeMs);
      expect(result.minAnswerMs, typed.minAnswerMs);
    });
  });
}
