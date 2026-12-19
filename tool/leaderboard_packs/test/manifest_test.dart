import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

Uint8List _hexBytes(String hex) {
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}

Future<SigningKey> _secondSigningKey(String seedHex, String keyId) async {
  final seed = _hexBytes(seedHex);
  final publicKey = encodeBase64UrlNoPad(await ed25519PublicKeyFromSeed(seed));
  return SigningKey(
    keyId: keyId,
    alg: 'Ed25519',
    seed: seed,
    publicKeyBase64Url: publicKey,
  );
}

void main() {
  final vectors = readJsonMap(fixturePath('v1/vectors.json'));
  final manifestFixture = readJsonMap(fixturePath('v1/manifest.test.json'));
  final trustPath = fixturePath('v1/trust.test.json');
  final keyPath = fixturePath('v1/test_signing_key.json');
  final trust = loadTrustConfigStrict(trustPath);

  group('manifest tooling with fixture manifest', () {
    test('unsigned manifest matches fixture and signs identically', () async {
      final unsigned = unsignedManifestPart(manifestFixture);
      final manifestSection = asMap(vectors['manifest']);
      expect(unsigned, asMap(manifestSection['unsigned']));
      final key = await SigningKey.load(keyPath);
      expect(key.keyId, manifestSection['testKeyId']);
      final signed = await signUnsignedManifestDocument(
        unsignedManifest: unsigned,
        key: key,
      );
      expect(signed, manifestFixture);
      expect(signed['signature'], manifestSection['signatureBase64Url']);
    });

    test('trust config verifies both acceptExisting and issueNew', () async {
      final decision = await verifyManifestWithTrust(
        manifest: manifestFixture,
        trustConfig: trust,
      );
      expect(decision.trustedForExisting, isTrue);
      expect(decision.trustedForNewIssuance, isTrue);
      expect(decision.signatureVerified, isTrue);
      expect(decision.bindingVerified, isTrue);
      expect(decision.manifestVersion, 1);
      expect(decision.keyId, 'test-lb-2026-01');
      expect(decision.reasons, isEmpty);
      expect(decision.toJson()['trustedForExisting'], isTrue);
    });

    test(
      'tamper, expiry, unknown version and alg mismatch fail closed',
      () async {
        Map<String, Object?> mutate(void Function(Map<String, Object?>) fn) {
          final copy = Map<String, Object?>.of(manifestFixture);
          fn(copy);
          return copy;
        }

        final tamperedBody = mutate((map) => map['issuedAt'] = 1767225600001);
        final tamperDecision = await verifyManifestWithTrust(
          manifest: tamperedBody,
          trustConfig: trust,
        );
        expect(tamperDecision.trustedForExisting, isFalse);
        expect(tamperDecision.reasons, contains('signature_invalid'));

        final signatureBytes = decodeBase64UrlNoPad(
          manifestFixture['signature']! as String,
        )!;
        final corruptedSignature = Uint8List.fromList(signatureBytes)
          ..[0] ^= 0x01;
        final tamperedSignature = mutate(
          (map) => map['signature'] = encodeBase64UrlNoPad(corruptedSignature),
        );
        expect(
          (await verifyManifestWithTrust(
            manifest: tamperedSignature,
            trustConfig: trust,
          )).trustedForExisting,
          isFalse,
        );

        final expired = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: trust,
          now: (manifestFixture['expiresAt']! as int) + 1,
        );
        expect(expired.trustedForExisting, isFalse);
        expect(expired.reasons, contains('manifest_expired'));

        final early = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: trust,
          now: (manifestFixture['issuedAt']! as int) - 1,
        );
        expect(early.reasons, contains('manifest_not_yet_valid'));

        final unknownVersionConfig = TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{},
        });
        final unknown = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: unknownVersionConfig,
        );
        expect(unknown.trustedForExisting, isFalse);
        expect(unknown.reasons, contains('version_unknown'));

        final raisedMinTrust = trust.withMinManifestVersionRaised(2);
        final belowMin = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: raisedMinTrust,
        );
        expect(belowMin.trustedForExisting, isFalse);
        expect(belowMin.reasons, contains('min_manifest_version'));

        final malformed = await verifyManifestWithTrust(
          manifest: mutate((map) => map['entries'] = 'bad'),
          trustConfig: trust,
        );
        expect(malformed.trustedForExisting, isFalse);
        expect(malformed.reasons, contains('manifest_invalid'));
      },
    );

    test('digest binding verifies without exposing a public key', () async {
      final unsigned = unsignedManifestPart(manifestFixture);
      final digest = sha256
          .convert(canonicalManifestBytes(unsigned))
          .toString();
      final digestTrust = TrustConfig.fromJson(<String, Object?>{
        'minManifestVersion': 1,
        'versions': <String, Object?>{
          '1': <String, Object?>{
            'keyId': 'digest-only',
            'alg': 'Ed25519',
            'manifestSha256': digest,
            'acceptExisting': true,
            'issueNew': false,
          },
        },
      });
      final decision = await verifyManifestWithTrust(
        manifest: manifestFixture,
        trustConfig: digestTrust,
      );
      expect(decision.bindingVerified, isTrue);
      expect(decision.signatureVerified, isFalse);
      expect(decision.trustedForExisting, isTrue);
      expect(decision.trustedForNewIssuance, isFalse);
      expect(decision.reasons, contains('not_in_issue_new'));

      final wrongDigestTrust = TrustConfig.fromJson(<String, Object?>{
        'minManifestVersion': 1,
        'versions': <String, Object?>{
          '1': <String, Object?>{
            'keyId': 'digest-only',
            'alg': 'Ed25519',
            'manifestSha256': 'f' * 64,
            'acceptExisting': true,
            'issueNew': true,
          },
        },
      });
      final denied = await verifyManifestWithTrust(
        manifest: manifestFixture,
        trustConfig: wrongDigestTrust,
      );
      expect(denied.trustedForExisting, isFalse);
      expect(denied.reasons, contains('digest_mismatch'));
    });
  });

  group('rotation and revocation', () {
    test(
      'rotates entries into a new manifest version without rebuilding packs',
      () async {
        final oldKey = await SigningKey.load(keyPath);
        final newKey = await _secondSigningKey('22' * 32, 'test-lb-2026-02');
        final rotated = await rotateSignedManifest(
          existingManifest: manifestFixture,
          newManifestVersion: 2,
          issuedAt: 1767225600000,
          expiresAt: 1790000000000,
          minManifestVersion: 2,
          key: newKey,
        );
        expect(rotated['manifestVersion'], 2);
        expect(rotated['minManifestVersion'], 2);
        expect(rotated['entries'], manifestFixture['entries']);
        expect(rotated['signature'], isNot(manifestFixture['signature']));
        expect(
          await verifyManifestSignature(
            manifest: rotated,
            publicKeyBase64Url: newKey.publicKeyBase64Url,
          ),
          isTrue,
        );
        expect(
          await verifyManifestSignature(
            manifest: rotated,
            publicKeyBase64Url: oldKey.publicKeyBase64Url,
          ),
          isFalse,
        );

        final rotationTrust = TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '1': <String, Object?>{
              'keyId': oldKey.keyId,
              'alg': 'Ed25519',
              'publicKey': oldKey.publicKeyBase64Url,
              'acceptExisting': true,
              'issueNew': false,
            },
            '2': <String, Object?>{
              'keyId': newKey.keyId,
              'alg': 'Ed25519',
              'publicKey': newKey.publicKeyBase64Url,
              'acceptExisting': true,
              'issueNew': true,
            },
          },
        });
        final rotatedDecision = await verifyManifestWithTrust(
          manifest: rotated,
          trustConfig: rotationTrust,
        );
        expect(rotatedDecision.trustedForExisting, isTrue);
        expect(rotatedDecision.trustedForNewIssuance, isTrue);
        expect(rotatedDecision.keyId, 'test-lb-2026-02');

        final oldDecision = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: rotationTrust,
        );
        expect(oldDecision.trustedForExisting, isTrue);
        expect(oldDecision.trustedForNewIssuance, isFalse);
        expect(oldDecision.reasons, contains('not_in_issue_new'));

        // Old key signing the new version fails the version 2 binding.
        final unsignedRotated = unsignedManifestPart(rotated);
        final oldKeySignedNewVersion = await signUnsignedManifestDocument(
          unsignedManifest: unsignedRotated,
          key: oldKey,
        );
        final wrongKeyDecision = await verifyManifestWithTrust(
          manifest: oldKeySignedNewVersion,
          trustConfig: rotationTrust,
        );
        expect(wrongKeyDecision.trustedForExisting, isFalse);
        expect(wrongKeyDecision.reasons, contains('signature_invalid'));

        // Rotation requires a strictly newer version.
        expect(
          () => rotateSignedManifest(
            existingManifest: manifestFixture,
            newManifestVersion: 1,
            issuedAt: 1,
            expiresAt: 2,
            minManifestVersion: 1,
            key: newKey,
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'revocation helpers only tighten issueNew or retire a version',
      () async {
        final revokedNew = trust.withIssueNewDisabled(1);
        final existingOnly = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: revokedNew,
        );
        expect(existingOnly.trustedForExisting, isTrue);
        expect(existingOnly.trustedForNewIssuance, isFalse);
        expect(trust.versions[1]!.issueNew, isTrue);
        final retired = trust.withVersionRetired(1);
        final retiredDecision = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: retired,
        );
        expect(retiredDecision.trustedForExisting, isFalse);
        expect(retiredDecision.trustedForNewIssuance, isFalse);
        expect(
          retiredDecision.reasons,
          containsAll(<String>['not_in_accept_existing', 'not_in_issue_new']),
        );
        expect(
          () => trust.withMinManifestVersionRaised(0),
          throwsArgumentError,
        );
        expect(() => trust.withIssueNewDisabled(9), throwsArgumentError);
        expect(() => trust.withVersionRetired(9), throwsArgumentError);
        expect(trust.toJson()['minManifestVersion'], 1);
      },
    );
  });

  group('trust config loading and validation', () {
    test('rejects duplicate bindings and malformed configs', () {
      const duplicateJson = '''
{
  "minManifestVersion": 1,
  "versions": {
    "1": {
      "keyId": "a",
      "alg": "Ed25519",
      "publicKey": "Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA",
      "acceptExisting": true,
      "issueNew": true
    },
    "1": {
      "keyId": "b",
      "alg": "Ed25519",
      "publicKey": "Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA",
      "acceptExisting": true,
      "issueNew": false
    }
  }
}
''';
      expect(
        () => TrustConfig.fromJsonString(duplicateJson),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(const <String, Object?>{
          'minManifestVersion': 1,
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 0,
          'versions': <String, Object?>{},
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '01': <String, Object?>{
              'keyId': 'x',
              'alg': 'Ed25519',
              'publicKey': 'a' * 43,
              'acceptExisting': true,
              'issueNew': true,
            },
          },
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '1': <String, Object?>{
              'keyId': 'x',
              'alg': 'Ed25519',
              'acceptExisting': true,
              'issueNew': true,
            },
          },
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '1': <String, Object?>{
              'keyId': 'x',
              'alg': 'Ed25519',
              'publicKey': 'short',
              'acceptExisting': true,
              'issueNew': true,
            },
          },
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '1': <String, Object?>{
              'keyId': 'x',
              'alg': 'Ed25519',
              'manifestSha256': 'not-a-digest',
              'acceptExisting': true,
              'issueNew': true,
            },
          },
        }),
        throwsFormatException,
      );
      expect(
        () => TrustConfig.fromJson(<String, Object?>{
          'minManifestVersion': 1,
          'versions': <String, Object?>{
            '1': <String, Object?>{
              'keyId': 'x',
              'alg': 'Ed25519',
              'publicKey': 'Db6z_jSBE7lqwomBLnfxZ97iqzlUtfEdVLNFK9iaIFA',
              'acceptExisting': true,
              'issueNew': true,
              'extra': 1,
            },
          },
        }),
        throwsFormatException,
      );
    });

    test(
      'fail-closed loader denies everything on missing or invalid files',
      () async {
        final temp = Directory.systemTemp.createTempSync('ssb_trust_');
        addTearDown(() => temp.deleteSync(recursive: true));
        final missing = loadTrustConfigFailClosed('${temp.path}/missing.json');
        expect(missing.isUsable, isFalse);
        final decisionMissing = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: missing,
        );
        expect(decisionMissing.trustedForExisting, isFalse);
        expect(decisionMissing.reasons, <String>['trust_config_invalid']);

        final brokenPath = '${temp.path}/broken.json';
        File(brokenPath)
            .writeAsStringSync('{"minManifestVersion": 1, "versions": ');
        final broken = loadTrustConfigFailClosed(brokenPath);
        expect(broken.isUsable, isFalse);
        final decisionBroken = await verifyManifestWithTrust(
          manifest: manifestFixture,
          trustConfig: broken,
        );
        expect(decisionBroken.trustedForExisting, isFalse);

        expect(
          () => loadTrustConfigStrict('${temp.path}/missing.json'),
          throwsStateError,
        );
      },
    );

    test('trust config round-trips to JSON', () {
      final json = trust.toJson();
      final reparsed = TrustConfig.fromJson(asMap(json));
      expect(reparsed.toJson(), json);
      expect(reparsed.versions[1]!.keyId, 'test-lb-2026-01');
    });
  });
}
