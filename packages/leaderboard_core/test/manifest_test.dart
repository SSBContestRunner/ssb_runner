import 'dart:typed_data';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  final vectors = loadVectors();
  final manifestSection = asMap(vectors['manifest']);
  final unsigned = asMap(manifestSection['unsigned']);
  final signed = readJsonMap(fixturePath('manifest.test.json'));
  final publicKey = manifestSection['publicKeyBase64Url']! as String;
  final key = readJsonMap(fixturePath('test_signing_key.json'));
  final seed = _hexToBytes(key['seedHex']! as String);

  group('manifest canonicalisation and signature', () {
    test('unsignedManifestPart drops signature fields only', () {
      expect(unsignedManifestPart(signed), unsigned);
      final withExtra = Map<String, Object?>.of(signed)
        ..['signatureBase64Url'] = signed['signature'];
      expect(unsignedManifestPart(withExtra), unsigned);
    });

    test('canonical bytes reject malformed manifests', () async {
      Map<String, Object?> mutate(void Function(Map<String, Object?>) fn) {
        final copy = Map<String, Object?>.of(unsigned);
        fn(copy);
        return copy;
      }

      final cases = <Map<String, Object?>>[
        mutate((map) => map['alg'] = 'RS256'),
        mutate((map) => map['manifestVersion'] = 0),
        mutate((map) => map['minManifestVersion'] = 2),
        mutate((map) => map['expiresAt'] = map['issuedAt']),
        mutate((map) => map['entries'] = <Object?>[]),
        mutate(
          (map) =>
              map['entries'] = <Object?>[...asList(map['entries']! as Object?)]
                  .reversed
                  .toList(),
        ),
        mutate((map) => map['extra'] = 1),
      ];
      // Empty entries are structurally valid; every other mutation is not.
      expect(canonicalManifestBytes(cases[4]), isNotEmpty);
      for (final index in <int>[0, 1, 2, 3, 5, 6]) {
        expect(
          () => canonicalManifestBytes(cases[index]),
          throwsFormatException,
          reason: 'case $index',
        );
      }

      final mutatedEntry = Map<String, Object?>.of(unsigned);
      final entries = <Object?>[];
      final first = Map<String, Object?>.of(
        asMap(asList(unsigned['entries']).first),
      )..['packHash'] = 'BAD';
      entries
        ..add(first)
        ..add(asList(unsigned['entries'])[1]);
      mutatedEntry['entries'] = entries;
      expect(() => canonicalManifestBytes(mutatedEntry), throwsFormatException);
    });

    test(
      'verifyManifestSignature fails closed on tamper and bad keys',
      () async {
        expect(
          await verifyManifestSignature(
            manifest: signed,
            publicKeyBase64Url: publicKey,
          ),
          isTrue,
        );

        String? encoded;
        final tampered = Map<String, Object?>.of(signed);
        encoded = encodeBase64UrlNoPad(
          Uint8List.fromList(_decodeSignature(signed)..[0] ^= 0x01),
        );
        tampered['signature'] = encoded;
        expect(
          await verifyManifestSignature(
            manifest: tampered,
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );

        final wrongVersion = Map<String, Object?>.of(signed)
          ..['minManifestVersion'] = 1
          ..['issuedAt'] = (signed['issuedAt']! as int) + 1;
        expect(
          await verifyManifestSignature(
            manifest: wrongVersion,
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );

        expect(
          await verifyManifestSignature(
            manifest: signed,
            publicKeyBase64Url: 'not a key',
          ),
          isFalse,
        );
        expect(
          await verifyManifestSignature(
            manifest: signed,
            publicKeyBase64Url: encodeBase64UrlNoPad(Uint8List(31)),
          ),
          isFalse,
        );
        expect(
          await verifyManifestSignature(
            manifest: Map<String, Object?>.of(signed)..remove('signature'),
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );
        expect(
          await verifyManifestSignature(
            manifest: Map<String, Object?>.of(signed)..['alg'] = 'ECDSA-P256',
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );
        expect(
          await verifyManifestSignature(
            manifest: Map<String, Object?>.of(signed)..['entries'] = 'bad',
            publicKeyBase64Url: publicKey,
          ),
          isFalse,
        );
      },
    );

    test('signManifestBytes reproduces the fixture signature', () async {
      final signature = await signManifestBytes(
        canonicalManifestBytes(unsigned),
        seed,
      );
      expect(
        encodeBase64UrlNoPad(signature),
        manifestSection['signatureBase64Url'],
      );
      expect(
        () =>
            signManifestBytes(canonicalManifestBytes(unsigned), Uint8List(31)),
        throwsArgumentError,
      );
      expect(
        () => ed25519PublicKeyFromSeed(Uint8List(31)),
        throwsArgumentError,
      );
    });

    test('base64url helpers reject padding and malformed input', () {
      expect(decodeBase64UrlNoPad(''), isNull);
      expect(decodeBase64UrlNoPad('AA=='), isNull);
      expect(decodeBase64UrlNoPad('A'), isNull);
      expect(decodeBase64UrlNoPad('***'), isNull);
      expect(decodeBase64UrlNoPad(encodeBase64UrlNoPad(<int>[1, 2, 3])), <int>[
        1,
        2,
        3,
      ]);
      expect(encodeBase64UrlNoPad(<int>[251, 255]), '-_8');
      expect(decodeBase64UrlNoPad('-_8'), <int>[251, 255]);
    });
  });
}

Uint8List _hexToBytes(String hex) {
  final bytes = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return bytes;
}

Uint8List _decodeSignature(Map<String, Object?> signed) {
  final decoded = decodeBase64UrlNoPad(signed['signature']! as String);
  return Uint8List.fromList(decoded!);
}
