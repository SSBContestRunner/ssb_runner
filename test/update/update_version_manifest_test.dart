import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/update_fakes.dart';

void main() {
  group('version and tag parsing', () {
    test('parses stable and prerelease tags and build formula', () {
      final stable = parseReleaseTag('v0.5.0')!;
      expect(stable.core, '0.5.0');
      expect(stable.tag, 'v0.5.0');
      expect(stable.isPrerelease, isFalse);
      expect(stable.isValidBuildNumber(500003), isTrue);
      expect(stable.isValidBuildNumber(5000030), isFalse);
      expect(stable.isValidBuildNumber(0), isFalse);
      expect(stable.isValidBuildNumber(-1), isFalse);
      expect(stable.prerelease, isNull);

      final alpha = parseReleaseTag('v0.4.0-alpha03')!;
      expect(alpha.kind, ReleaseKind.alpha);
      expect(alpha.serial, 3);
      expect(alpha.tag, 'v0.4.0-alpha03');
      expect(alpha.isValidBuildNumber(400003), isTrue);
      expect(alpha.prerelease, isA<PrereleaseId>());

      expect(parseReleaseTag('v0.4.0-alpha-03'), isNull);
      expect(parseReleaseTag('v0.4.0-alpha00'), isNull);
      expect(parseReleaseTag('v0.4.0-alpha1000'), isNull);
      expect(parseReleaseTag('v0.4.0-beta01')!.kind, ReleaseKind.beta);
      expect(parseReleaseTag('v0.4.0-rc02')!.kind, ReleaseKind.rc);
      expect(parseReleaseTag('bad'), isNull);
    });

    test('compares core versions and prerelease ordering', () {
      final stable = parseReleaseTag('v0.5.0')!;
      final alpha = parseReleaseTag('v0.5.0-alpha02')!;
      final beta = parseReleaseTag('v0.5.0-beta01')!;
      final older = parseReleaseTag('v0.4.9')!;
      expect(stable.compareCore(older), greaterThan(0));
      expect(older.compareCore(stable), lessThan(0));
      expect(
        parseReleaseTag('v0.5.1')!.compareCore(parseReleaseTag('v0.5.0')!),
        greaterThan(0),
      );
      expect(alpha.compareTo(beta), lessThan(0));
      expect(alpha.compareTo(alpha), 0);
      expect(stable.compareTo(alpha), greaterThan(0));
      expect(alpha.compareTo(stable), lessThan(0));
      expect(parseReleaseTag('v0.5.0-alpha01')!.compareTo(alpha), lessThan(0));
    });

    test('parses core version and build number from package metadata', () {
      expect(parseCoreVersion('0.4.0')!.core, '0.4.0');
      expect(parseCoreVersion('0.4'), isNull);
      expect(parseCoreVersion(null), isNull);
      expect(parseBuildNumber('400003'), 400003);
      expect(parseBuildNumber('0'), isNull);
      expect(parseBuildNumber('abc'), isNull);
      expect(parseBuildNumber(null), isNull);
    });

    test('exposes asset keys, errors and offers for UI consumers', () async {
      const key = UpdateAssetKey(
        platform: UpdatePlatform.linux,
        arch: UpdateArch.universal,
        kind: UpdateAssetKind.deb,
      );
      expect(key.toString(), 'linux/universal/deb');
      expect(
        () =>
            expectedAssetName(version: '0.5.0', buildNumber: 500001, key: key),
        throwsArgumentError,
      );
      expect(
        const UpdateException(UpdateFailure.http).toString(),
        'UpdateException(http)',
      );
      expect(
        const UpdateException(UpdateFailure.http, 'boom').toString(),
        'boom',
      );
      expect(const UpdateOffer().hasUpdate, isFalse);
      final update = await buildSignedUpdate();
      expect(UpdateOffer(candidate: update.candidate).hasUpdate, isTrue);
    });

    test('channel accepts only its eligible release kinds', () {
      expect(UpdateChannel.stable.accepts(ReleaseKind.stable), isTrue);
      expect(UpdateChannel.stable.accepts(ReleaseKind.alpha), isFalse);
      expect(UpdateChannel.preview.accepts(ReleaseKind.alpha), isTrue);
      expect(UpdateChannel.preview.accepts(ReleaseKind.beta), isFalse);
      expect(UpdateChannel.preview.accepts(ReleaseKind.rc), isFalse);
      expect(parseUpdateChannel('preview'), UpdateChannel.preview);
      expect(parseUpdateChannel('bogus'), UpdateChannel.stable);
      expect(parseUpdateChannel(null), UpdateChannel.stable);
    });
  });

  group('manifest parsing and signature', () {
    test(
      'accepts a valid manifest and rejects format/field corruption',
      () async {
        final update = await buildSignedUpdate();
        expect(update.manifest.assetFor(windowsInstallerKey), isNotNull);
        expect(update.manifest.prerelease, isFalse);
        expect(
          update.manifest.assetFor(
            const UpdateAssetKey(
              platform: UpdatePlatform.windows,
              arch: UpdateArch.universal,
              kind: UpdateAssetKind.dmg,
            ),
          ),
          isNull,
        );
        final decoded = jsonDecode(utf8.decode(update.manifestBytes));
        expect(decoded, isA<Map<String, Object?>>());

        void expectRejected(Object? value) {
          final bytes = value is String
              ? utf8.encode(value)
              : value is List<int>
              ? value
              : utf8.encode(jsonEncode(value));
          expect(() => parseUpdateManifest(bytes), throwsFormatException);
        }

        final base =
            jsonDecode(utf8.decode(update.manifestBytes))!
                as Map<String, Object?>;
        expectRejected('[]');
        expectRejected('{bad');
        expectRejected({...base, 'extra': 1});
        expectRejected({...base, 'schemaVersion': 2});
        expectRejected({...base, 'repository': 'other/repo'});
        expectRejected({...base, 'keyId': ''});
        expectRejected({...base, 'keyId': 5});
        expectRejected({...base, 'tag': 'v0.4.0-alpha-03'});
        expectRejected({...base, 'version': '0.6.0'});
        expectRejected({...base, 'buildNumber': '500001'});
        expectRejected({...base, 'buildNumber': 500002});
        expectRejected({...base, 'prerelease': 'false'});
        expectRejected({...base, 'prerelease': true});
        expectRejected({...base, 'assets': <Object?>[]});

        final assets = base['assets']! as List<Object?>;
        expectRejected({
          ...base,
          'assets': [...assets, assets.first],
        });
        expectRejected({
          ...base,
          'assets': [assets.first, ...assets.skip(2)],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'platform': 'plan9'},
            ...assets.skip(1),
          ],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'name': '../evil.exe'},
            ...assets.skip(1),
          ],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'size': 0},
            ...assets.skip(1),
          ],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'sha256': 'ABC'},
            ...assets.skip(1),
          ],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'extra': 1},
            ...assets.skip(1),
          ],
        });
        expectRejected({
          ...base,
          'assets': [...assets.skip(1), 'not-a-map'],
        });
        expectRejected({
          ...base,
          'assets': [
            {...(assets.first! as Map<String, Object?>), 'size': 'x'},
            ...assets.skip(1),
          ],
        });
      },
    );

    test(
      'verifies the documented example vector and rejects tampering',
      () async {
        final example = {
          'schemaVersion': 1,
          'keyId': 'local-test',
          'repository': 'SSBContestRunner/ssb_runner',
          'tag': 'v0.4.0-alpha03',
          'version': '0.4.0',
          'buildNumber': 400003,
          'prerelease': true,
          'assets': [
            {
              'platform': 'windows',
              'arch': 'x64',
              'kind': 'inno-installer',
              'name': 'ssb_runner-0.4.0+400003-windows-setup.exe',
              'size': 17004339,
              'sha256': 'cb659c52fb7f6fba8d23498913b12a8d1993a22e40e756a26d06511eda102643',
            },
            {
              'platform': 'windows',
              'arch': 'x64',
              'kind': 'portable-zip',
              'name': 'ssb_runner-0.4.0+400003-windows.zip',
              'size': 22864492,
              'sha256': '6d93ed5b65164c2785d303bf13873b0b1f0305e0b4c99fad3168540912533955',
            },
            {
              'platform': 'linux',
              'arch': 'x64',
              'kind': 'appimage',
              'name': 'ssb_runner-0.4.0+400003-linux.AppImage',
              'size': 18184696,
              'sha256': 'f5cc38b1fadd85dca2e86daa230259a1f9ca1041eb3925d1a0735b12ce90c30a',
            },
            {
              'platform': 'linux',
              'arch': 'x64',
              'kind': 'deb',
              'name': 'ssb_runner-0.4.0+400003-linux.deb',
              'size': 14667438,
              'sha256': 'd332f0db4703224d5b0666442d4f8836a93a4f24510e637ab39e81c0fb1a04e3',
            },
            {
              'platform': 'linux',
              'arch': 'x64',
              'kind': 'portable-zip',
              'name': 'ssb_runner-0.4.0+400003-linux.zip',
              'size': 19645227,
              'sha256': 'a73217dbed3c2bd7bdcb265e2cc2d9962ec2a6a132720b2d3f0d9c830a65ccd2',
            },
            {
              'platform': 'macos',
              'arch': 'universal',
              'kind': 'dmg',
              'name': 'ssb_runner-0.4.0+400003-macos.dmg',
              'size': 30616017,
              'sha256': 'f1737f322de5d31825bd1b5ff097ad78df0583de3f18ec07639cd5ee9611e7a1',
            },
          ],
        };
        final bytes = Uint8List.fromList(utf8.encode(jsonEncode(example)));
        expect(
          sha256.convert(bytes).toString(),
          'd7bc62d573e246d940fa2db98ced5118462cd40bc6ab76d0f2ed1d23561cd359',
        );
        final signature = base64Decode(
          'SBe7m/YIiePK474xa8g6oomrMyife1yyhmpK2NXyJ+HLMdLEDJUDBCCdIiOli/'
          'ObqpEcrayjWuOYgIqgh/CgBg==',
        );
        const publicKey = TrustedUpdateKey(
          keyId: 'local-test',
          publicKeyBase64: '4RY4asIC/M/DD6xmRH0ZTVtGRss6Em/cazijfWw9FvQ=',
        );
        expect(
          await verifyUpdateManifestSignature(
            manifestBytes: bytes,
            signatureBytes: base64Encode(signature).codeUnits,
            expectedKeyId: 'local-test',
            trustedKeys: [publicKey],
          ),
          isTrue,
        );
        expect(
          await verifyUpdateManifestSignature(
            manifestBytes: [...bytes, 10],
            signatureBytes: base64Encode(signature).codeUnits,
            expectedKeyId: 'local-test',
            trustedKeys: [publicKey],
          ),
          isFalse,
        );
        expect(
          await verifyUpdateManifestSignature(
            manifestBytes: bytes,
            signatureBytes: base64Encode(signature).codeUnits,
            expectedKeyId: 'wrong-key',
            trustedKeys: [publicKey],
          ),
          isFalse,
        );
        final parsed = parseUpdateManifest(bytes);
        expect(parsed.assets, hasLength(6));
        expect(parsed.prerelease, isTrue);
      },
    );

    test('rejects malformed signatures and unknown keys', () async {
      final update = await buildSignedUpdate();
      final key = update.trustedKey;
      Future<bool> verify({
        required List<int> sig,
        required List<TrustedUpdateKey> keys,
        String keyId = 'test-key',
      }) {
        return verifyUpdateManifestSignature(
          manifestBytes: update.manifestBytes,
          signatureBytes: sig,
          expectedKeyId: keyId,
          trustedKeys: keys,
        );
      }

      expect(
        await verify(sig: utf8.encode('not base64!!'), keys: [key]),
        isFalse,
      );
      expect(await verify(sig: utf8.encode(''), keys: [key]), isFalse);
      expect(
        await verify(sig: base64Encode([1, 2, 3]).codeUnits, keys: [key]),
        isFalse,
      );
      expect(await verify(sig: utf8.encode('A' * 200), keys: [key]), isFalse);
      expect(decodeUpdateSignatureFile(const [0xC3, 0x28]), isNull);
      expect(
        await verify(
          sig: base64Encode(update.signatureBytes).codeUnits,
          keys: [
            const TrustedUpdateKey(keyId: 'bad', publicKeyBase64: ''),
            const TrustedUpdateKey(keyId: 'bad2', publicKeyBase64: 'AAAA'),
            const TrustedUpdateKey(keyId: 'bad3', publicKeyBase64: '!!!!'),
            key,
          ],
        ),
        isTrue,
      );
      expect(
        await verify(
          sig: base64Encode(update.signatureBytes).codeUnits,
          keys: [key],
          keyId: 'wrong-id',
        ),
        isFalse,
      );
      final other = await buildSignedUpdate(seedBase64: _otherSeed);
      expect(
        await verify(
          sig: base64Encode(update.signatureBytes).codeUnits,
          keys: [other.trustedKey],
        ),
        isFalse,
      );
    });
  });

  group('strict JSON', () {
    test('rejects duplicate keys, trailing data and deep nesting', () {
      expect(
        () => parseStrictJsonBytes(utf8.encode('{} {}')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a":1,"a":2}')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('[1,]')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a":}')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a" 1}')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a":1')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a":1,}')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('tru')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('01')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('"unterminated')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode(r'"bad\"')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('"\u0001"')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('[' * 70 + ']' * 70)),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('{"a"')),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(utf8.encode('[1 2]')),
        throwsFormatException,
      );
      expect(
        parseStrictJsonBytes(
          utf8.encode(
            r' [1, "x\u0041", true, false, null, -1.5e2, {"a": []}] ',
          ),
        ),
        [
          1,
          'xA',
          true,
          false,
          null,
          -150.0,
          {'a': <Object?>[]},
        ],
      );
      expect(
        parseStrictJsonBytes(utf8.encode('{}')),
        isA<Map<String, Object?>>(),
      );
      expect(parseStrictJsonBytes(utf8.encode('[]')), isA<List<Object?>>());
    });
  });
}

const String _otherSeed = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
