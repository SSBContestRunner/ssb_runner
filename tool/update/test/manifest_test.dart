import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_update_tool/src/manifest.dart';
import 'package:ssb_update_tool/src/release.dart';
import 'package:test/test.dart';

Directory _tempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

const _seedBase64 = 'MRzID3KRhCPnM14QPme/N8ZSKkMSLOijZ5wiY1R07bw=';

void main() {
  group('release identity', () {
    test('accepts stable and prerelease tags matching pubspec', () {
      final stable = parseReleaseIdentity(
        tag: 'v0.4.0',
        pubspecVersion: '0.4.0+400003',
      );
      expect(stable.version, '0.4.0');
      expect(stable.buildNumber, 400003);
      expect(stable.prerelease, isFalse);

      final alpha = parseReleaseIdentity(
        tag: 'v0.4.0-alpha03',
        pubspecVersion: '0.4.0+400003',
      );
      expect(alpha.prerelease, isTrue);
      expect(
        alpha.assetName(releaseAssetSpecs.first),
        contains('0.4.0+400003'),
      );
    });

    test('rejects legacy tags, mismatched versions and bad builds', () {
      expect(
        () => parseReleaseIdentity(
          tag: 'v0.3.0-alpha-04',
          pubspecVersion: '0.3.0+300004',
        ),
        throwsFormatException,
      );
      expect(
        () =>
            parseReleaseIdentity(tag: 'v0.5.0', pubspecVersion: '0.4.0+400003'),
        throwsFormatException,
      );
      expect(
        () =>
            parseReleaseIdentity(tag: 'v0.4.0', pubspecVersion: '0.4.0+401003'),
        throwsFormatException,
      );
      expect(
        () => parseReleaseIdentity(tag: 'v0.4.0', pubspecVersion: '0.4.0+abc'),
        throwsFormatException,
      );
      expect(
        () => parseReleaseIdentity(
          tag: 'v0.4.0-alpha00',
          pubspecVersion: '0.4.0+400003',
        ),
        throwsFormatException,
      );
    });

    test('manifest bytes include all six assets and match digests', () {
      final identity = parseReleaseIdentity(
        tag: 'v0.4.0-alpha03',
        pubspecVersion: '0.4.0+400003',
      );
      final bytes = <String, List<int>>{
        for (final spec in releaseAssetSpecs)
          identity.assetName(spec): utf8.encode(spec.kind),
      };
      final manifest = utf8.decode(
        buildManifestBytes(identity: identity, keyId: 'k', assetBytes: bytes),
      );
      expect(manifest, isNot(contains('\n')));
      final Object? raw = jsonDecode(manifest);
      expect(raw, isA<Map<String, Object?>>());
      final decoded = raw! as Map<String, Object?>;
      expect(decoded['schemaVersion'], manifestSchemaVersion);
      final assets = decoded['assets']! as List<Object?>;
      expect(assets, hasLength(6));
      final first = assets.first! as Map<String, Object?>;
      expect(
        first['sha256'],
        sha256.convert(utf8.encode('inno-installer')).toString(),
      );
      final macos = assets.last! as Map<String, Object?>;
      expect(macos['platform'], 'macos');
      expect(macos['arch'], 'arm64');
      expect(macos['name'], endsWith('-macos-arm64.dmg'));
      expect(
        () => buildManifestBytes(
          identity: identity,
          keyId: 'k',
          assetBytes: const {},
        ),
        throwsStateError,
      );
    });
  });

  group('signing', () {
    test(
      'signs the raw bytes and verifies with the derived public key',
      () async {
        final message = utf8.encode('hello manifest');
        final signature = await signManifestBytes(
          manifestBytes: message,
          seedBase64: _seedBase64,
        );
        final keyPair = await Ed25519().newKeyPairFromSeed(
          base64Decode(_seedBase64),
        );
        final publicKey = await keyPair.extractPublicKey();
        expect(publicKey.bytes, hasLength(32));
        final valid = await Ed25519().verify(
          message,
          signature: Signature(signature, publicKey: publicKey),
        );
        expect(valid, isTrue);
        final tampered = await Ed25519().verify([
          ...message,
          10,
        ], signature: Signature(signature, publicKey: publicKey));
        expect(tampered, isFalse);
      },
    );

    test('rejects malformed signing seeds', () async {
      await expectLater(
        signManifestBytes(manifestBytes: [1], seedBase64: 'not-base64!!'),
        throwsFormatException,
      );
      await expectLater(
        signManifestBytes(manifestBytes: [1], seedBase64: base64Encode([1])),
        throwsFormatException,
      );
    });
  });

  group('staging and manifest writing', () {
    late ReleaseIdentity identity;
    late Map<String, List<int>> packages;

    setUp(() {
      identity = parseReleaseIdentity(
        tag: 'v0.4.0-alpha03',
        pubspecVersion: '0.4.0+400003',
      );
      packages = {
        for (final spec in releaseAssetSpecs)
          identity.assetName(spec): utf8.encode('pkg-${spec.kind}'),
      };
    });

    void writeArtifacts(String artifactsDir) {
      for (final group in {
        'ssb-runner-windows',
        'ssb-runner-linux',
        'ssb-runner-macos',
      }) {
        final dir = Directory(p.join(artifactsDir, group))
          ..createSync(recursive: true);
        for (final spec in releaseAssetSpecs.where(
          (s) => s.artifactGroup == group,
        )) {
          final name = identity.assetName(spec);
          File(p.join(dir.path, name)).writeAsBytesSync(packages[name]!);
        }
      }
    }

    test('stages exactly six packages and rejects unexpected files', () {
      final root = _tempDir('ssb_update_stage');
      final artifacts = p.join(root.path, 'artifacts');
      final release = p.join(root.path, 'release');
      writeArtifacts(artifacts);

      final staged = stageReleaseArtifacts(
        identity: identity,
        artifactsDir: artifacts,
        releaseDir: release,
      );
      expect(staged, hasLength(6));
      expect(Directory(release).listSync(), hasLength(6));

      File(p.join(artifacts, 'ssb-runner-linux', 'metrics.json'))
          .writeAsStringSync('{}');
      expect(
        () => stageReleaseArtifacts(
          identity: identity,
          artifactsDir: artifacts,
          releaseDir: p.join(root.path, 'release2'),
        ),
        throwsStateError,
      );
    });

    test('rejects missing groups, missing packages and non-empty output', () {
      final root = _tempDir('ssb_update_missing');
      final artifacts = p.join(root.path, 'artifacts');
      expect(
        () => stageReleaseArtifacts(
          identity: identity,
          artifactsDir: artifacts,
          releaseDir: p.join(root.path, 'release'),
        ),
        throwsStateError,
      );
      writeArtifacts(artifacts);
      final missing = p.join(
        artifacts,
        'ssb-runner-macos',
        identity.assetName(releaseAssetSpecs.last),
      );
      File(missing).deleteSync();
      expect(
        () => stageReleaseArtifacts(
          identity: identity,
          artifactsDir: artifacts,
          releaseDir: p.join(root.path, 'release'),
        ),
        throwsStateError,
      );
      writeArtifacts(artifacts);
      final nonEmpty = p.join(root.path, 'busy');
      Directory(nonEmpty).createSync();
      File(p.join(nonEmpty, 'x')).writeAsStringSync('x');
      expect(
        () => stageReleaseArtifacts(
          identity: identity,
          artifactsDir: artifacts,
          releaseDir: nonEmpty,
        ),
        throwsStateError,
      );
    });

    test(
      'writes manifest and signature and rejects extra release files',
      () async {
        final release = _tempDir('ssb_update_output');
        for (final entry in packages.entries) {
          File(p.join(release.path, entry.key)).writeAsBytesSync(entry.value);
        }
        await writeSignedManifest(
          identity: identity,
          releaseDir: release.path,
          keyId: 'test-key',
          seedBase64: _seedBase64,
        );
        final manifest = File(p.join(release.path, 'update-manifest.json'))
            .readAsBytesSync();
        final signature = File(p.join(release.path, 'update-manifest.json.sig'))
            .readAsBytesSync();
        expect(utf8.decode(signature).trim(), hasLength(88));
        final decoded =
            jsonDecode(utf8.decode(manifest)) as Map<String, Object?>;
        expect(decoded['keyId'], 'test-key');
        final keyPair = await Ed25519().newKeyPairFromSeed(
          base64Decode(_seedBase64),
        );
        final valid = await Ed25519().verify(
          manifest,
          signature: Signature(
            base64Decode(utf8.decode(signature).trim()),
            publicKey: await keyPair.extractPublicKey(),
          ),
        );
        expect(valid, isTrue);

        File(p.join(release.path, 'index.html')).writeAsStringSync('x');
        await expectLater(
          writeSignedManifest(
            identity: identity,
            releaseDir: release.path,
            keyId: 'test-key',
            seedBase64: _seedBase64,
          ),
          throwsStateError,
        );
      },
    );
  });
}
