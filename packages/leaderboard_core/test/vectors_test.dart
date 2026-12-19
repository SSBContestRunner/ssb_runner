import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  final vectors = loadVectors();

  group('constants', () {
    test('match the frozen vectors', () {
      final constants = asMap(vectors['constants']);
      expect(vectors['protocolVersion'], kProtocolVersion);
      expect(vectors['rulesetVersion'], kRulesetVersion);
      expect(vectors['generatorVersion'], kGeneratorVersion);
      expect(vectors['contentVersion'], kContentVersion);
      expect(vectors['seedPoolVersion'], kSeedPoolVersion);
      expect(constants['startGraceMs'], kStartGraceMs);
      expect(constants['submitGraceMs'], kSubmitGraceMs);
      expect(constants['clockToleranceMs'], kClockToleranceMs);
      expect(constants['durationSeconds'], kDurationSeconds);
      expect(constants['durationMs'], kDurationMs);
      expect(constants['expiresAfterIssueMs'], kExpiresAfterIssueMs);
      expect(constants['firstServedMaxMs'], kFirstServedMaxMs);
      expect(constants['malformedAttemptLimit'], kMalformedAttemptLimit);
      expect(constants['payloadMaxBytes'], kPayloadMaxBytes);
      expect(constants['rawFieldMaxChars'], kRawFieldMaxChars);
      expect(constants['consentVersion'], kConsentVersion);
    });
  });

  group('normalization vectors', () {
    final cases = asList(vectors['normalization']);
    for (var i = 0; i < cases.length; i++) {
      final entry = asMap(cases[i]);
      final kind = entry['kind']! as String;
      final input = entry['input']! as String;
      final ok = entry['ok']! as bool;
      test('case $i ($kind) $input', () {
        if (kind == 'callsign') {
          expect(normalizeCallsign(input), ok ? entry['normalized'] : isNull);
          expect(isValidCallsign(input), ok);
        } else {
          final contestId = entry['contestId']! as String;
          expect(
            normalizeExchange(input, contestId),
            ok ? entry['normalized'] : isNull,
          );
          expect(isValidExchange(input, contestId), ok);
        }
      });
    }
  });

  group('pack vectors', () {
    for (final name in const <String>['small', 'legacy']) {
      test('$name pack and binary fixture', () {
        final pack = packFromVectors(vectors, name);
        final hashes = asMap(asMap(vectors['packs'])['hashes'])[name]!;
        final expected = asMap(hashes);
        final binary = readBytes('pack.$name.lbp1.bin');

        expect(pack.packHash, expected['packHash']);
        expect(pack.objectSha256, expected['objectSha256']);
        expect(pack.objectKey, expected['objectKey']);
        expect(pack.encodeBytes(), binary);
        expect(pack.encodeBytes().length, expected['bytesLength']);

        final decoded = RankedPack.decodeBytes(binary);
        expect(decoded.toJson(), pack.toJson());
        expect(decoded.packHash, pack.packHash);
        expect(decoded.encodeBytes(), binary);
        expect(decoded.toJson(), pack.toJson());
      });
    }

    test('packHash sensitivity matches the vectors', () {
      final smallMap = asMap(asMap(vectors['packs'])['small']);
      final baseHash = canonicalPackHash(smallMap);
      final cases = asList(asMap(vectors['packs'])['hashSensitivity']);
      for (final raw in cases) {
        final entry = asMap(raw);
        final field = entry['field']! as String;
        final changed = Map<String, Object?>.of(smallMap)
          ..[field] = entry['value'];
        final changedHash = canonicalPackHash(changed);
        expect(
          changedHash != baseHash,
          entry['differsFromSmall'],
          reason: 'field $field',
        );
      }
      final withPoolEpoch = Map<String, Object?>.of(smallMap)
        ..['poolEpoch'] = 123
        ..['manifestVersion'] = 9;
      expect(canonicalPackHash(withPoolEpoch), baseHash);
      final smallHashes = asMap(
        asMap(asMap(vectors['packs'])['hashes'])['small'],
      );
      expect(baseHash, smallHashes['packHash']);
    });
  });

  group('payload vectors', () {
    for (final raw in asList(vectors['payloads'])) {
      final entry = asMap(raw);
      final name = entry['name']! as String;
      test(name, () {
        final payloadMap = asMap(entry['payload']);
        expect(payloadSha256(payloadMap), entry['sha256']);
        final typed = SubmissionPayload(
          ticketId: payloadMap['ticketId']! as String,
          runId: payloadMap['runId']! as String,
          packHash: payloadMap['packHash']! as String,
          finishedAtMs: payloadMap['finishedAtMs']! as int,
          served: servedEventsFromJson(payloadMap['served']),
          answers: answersFromJson(payloadMap['answers']),
        );
        expect(payloadSha256(typed), entry['sha256']);
        expect(typed.sha256, entry['sha256']);
        expect(payloadSha256(typed.toPayloadMap()), entry['sha256']);
      });
    }
  });

  group('scoring vectors', () {
    for (final raw in asList(vectors['scoring'])) {
      final entry = asMap(raw);
      final name = entry['name']! as String;
      test(name, () {
        final pack = packFromVectors(vectors, entry['pack']! as String);
        final result = settleVerified(
          pack: pack,
          stationContinent: entry['stationContinent']! as String,
          served: servedEventsFromJson(entry['served']),
          answers: answersFromJson(entry['answers']),
        );
        final expected = asMap(entry['expected']);
        expect(result.verifiedScore, expected['verifiedScore']);
        expect(result.verifiedQsoCount, expected['verifiedQsoCount']);
        expect(result.normalizedScore, expected['normalizedScore']);
        expect(result.correctBase, expected['correctBase']);
        expect(result.correctMultipliers, expected['correctMultipliers']);
        expect(result.penalizedBase, expected['penalizedBase']);
        expect(result.penalizedCount, expected['penalizedCount']);
        expect(result.nilCount, expected['nilCount']);
        expect(result.maxScoreForServed, expected['maxScoreForServed']);
        expect(
          result.dedupedServedOrdinals,
          (expected['dedupedServedOrdinals']! as List<Object?>).cast<int>(),
        );
        expect(
          result.dedupedAnswerOrdinals,
          (expected['dedupedAnswerOrdinals']! as List<Object?>).cast<int>(),
        );
      });
    }
  });

  group('timeline vectors', () {
    final smallPack = packFromVectors(vectors, 'small');
    for (final raw in asList(vectors['timeline'])) {
      final entry = asMap(raw);
      final name = entry['name']! as String;
      test(name, () {
        final input = asMap(entry['input']);
        final result = validateTimeline(
          TimelineInput(
            issuedAt: input['issuedAt']! as int,
            startedAt: input['startedAt'] as int?,
            expiresAt: input['expiresAt']! as int,
            now: input['now']! as int,
            finishedAtMs: input['finishedAtMs']! as int,
            served: servedEventsFromJson(input['served']),
            answers: answersFromJson(input['answers']),
            pack: smallPack,
          ),
        );
        final expected = asMap(entry['expected']);
        expect(result.ok, expected['ok']);
        if (!(expected['ok']! as bool)) {
          expect(result.code, expected['code']);
        }
      });
    }
  });

  group('board and window vectors', () {
    test('boardKey matches the vector', () {
      final board = asMap(vectors['board']);
      final inputs = asMap(board['inputs']);
      expect(boardKeyFor(inputs), board['boardKey']);
    });

    test('window cases match the vectors', () {
      for (final raw in asList(asMap(vectors['board'])['windowCases'])) {
        final entry = asMap(raw);
        final endedAtMs = entry['endedAtMs']! as int;
        expect(isoWeekKey(endedAtMs), entry['week'], reason: '$endedAtMs');
        expect(monthKey(endedAtMs), entry['month'], reason: '$endedAtMs');
        expect(windowKeysForEndedAt(endedAtMs), <String>[
          entry['all']! as String,
          entry['week']! as String,
          entry['month']! as String,
        ]);
      }
    });
  });

  group('manifest vectors', () {
    test(
      'canonical bytes and signature verify against trust.test.json',
      () async {
        final manifestSection = asMap(vectors['manifest']);
        final unsigned = asMap(manifestSection['unsigned']);
        final bytes = canonicalManifestBytes(unsigned);
        expect(sha256Hex(bytes), manifestSection['canonicalBytesSha256']);

        final signed = readJsonMap(fixturePath('manifest.test.json'));
        expect(signed, unsignedWithSignature(unsigned, manifestSection));
        expect(signed['signature'], manifestSection['signatureBase64Url']);

        final trust = readJsonMap(fixturePath('trust.test.json'));
        final version = asMap(asMap(trust['versions'])['1']);
        expect(version['keyId'], manifestSection['testKeyId']);
        final publicKey = version['publicKey']! as String;
        expect(publicKey, manifestSection['publicKeyBase64Url']);

        expect(
          await verifyManifestSignature(
            manifest: signed,
            publicKeyBase64Url: publicKey,
          ),
          isTrue,
        );

        final key = readJsonMap(fixturePath('test_signing_key.json'));
        expect(key['publicKeyBase64Url'], publicKey);
        final seed = _hexToBytes(key['seedHex']! as String);
        final derived = await ed25519PublicKeyFromSeed(seed);
        expect(encodeBase64UrlNoPad(derived), publicKey);
        final signatureBytes = await signManifestBytes(bytes, seed);
        expect(encodeBase64UrlNoPad(signatureBytes), signed['signature']);

        final tampered = Map<String, Object?>.of(signed)
          ..['manifestVersion'] = 2;
        expect(
          await verifyManifestSignature(
            manifest: tampered,
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );
      },
    );
  });
}

Map<String, Object?> unsignedWithSignature(
  Map<String, Object?> unsigned,
  Map<String, Object?> manifestSection,
) {
  return <String, Object?>{
    ...unsigned,
    'signature': manifestSection['signatureBase64Url'],
  };
}

Uint8List _hexToBytes(String hex) {
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}
