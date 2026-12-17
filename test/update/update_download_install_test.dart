import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/update/install_probe.dart';
import 'package:ssb_runner/platform/update/io_update_file_store.dart';
import 'package:ssb_runner/platform/update/update_host_actions_native.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/update_fakes.dart';

void main() {
  group('downloader', () {
    late SignedUpdate update;
    late DownloadTarget target;
    late UpdateAsset asset;
    late Uri directUri;
    late String partPath;
    late MemoryFileStore files;

    setUp(() async {
      update = await buildSignedUpdate();
      asset = update.manifest.assetFor(windowsInstallerKey)!;
      target = DownloadTarget(
        target: const ReleaseTarget(
          tag: 'v0.5.0',
          version: '0.5.0',
          buildNumber: 500001,
        ),
        asset: asset,
        manifestSha256: update.candidate.manifestSha256,
      );
      directUri = updateReleaseAssetUri('v0.5.0', asset.name);
      partPath =
          'update/cache/${update.candidate.manifestSha256}/'
          '${updateAssetKeyId(asset.key)}_${asset.sha256}.part';
      files = MemoryFileStore();
    });

    UpdateDownloader downloader(
      FakeUpdateTransport transport, {
      UpdateDownloadConfig config = const UpdateDownloadConfig(),
    }) {
      return UpdateDownloader(
        files: files,
        transport: transport,
        appVersion: '0.4.0',
        config: config,
      );
    }

    test(
      'downloads, verifies, promotes and reuses the verified cache',
      () async {
        final transport = FakeUpdateTransport()
          ..reply(
            directUri,
            chunks: [
              update.assetBytes[asset.name]!.sublist(0, 10),
              update.assetBytes[asset.name]!.sublist(10),
            ],
          );
        final progress = <int>[];
        final token = UpdateCancelToken();
        final first = await downloader(transport).download(
          target: target,
          urls: [directUri],
          onProgress: (received, total) {
            expect(total, asset.size);
            progress.add(received);
          },
          cancel: token,
        );
        expect(first.status, DownloadStatus.completed);
        expect(first.absolutePath, '/memory/${updateCachePath(target)}');
        expect(
          files.files[updateCachePath(target)],
          assetBytesFor(update, asset),
        );
        expect(progress.last, asset.size);
        expect(
          transport.requestHeaders.single['user-agent'],
          'SSB-Runner/0.4.0',
        );
        expect(transport.requestHeaders.single.containsKey('range'), isFalse);

        final second = await downloader(transport).download(
          target: target,
          urls: [directUri],
          onProgress: (_, _) {},
          cancel: UpdateCancelToken(),
        );
        expect(second.status, DownloadStatus.completed);
        expect(transport.requests, hasLength(1));
      },
    );

    test('resumes a partial file with a validated 206 response', () async {
      final body = assetBytesFor(update, asset);
      final split = body.length ~/ 2;
      files.files[partPath] = body.sublist(0, split);
      final transport = FakeUpdateTransport()
        ..reply(
          directUri,
          statusCode: 206,
          headers: {
            'content-range': 'bytes $split-${body.length - 1}/${body.length}',
          },
          body: body.sublist(split),
        );
      final progress = <int>[];
      final result = await downloader(transport).download(
        target: target,
        urls: [directUri],
        onProgress: (received, total) => progress.add(received),
        cancel: UpdateCancelToken(),
      );
      expect(
        result.status,
        DownloadStatus.completed,
        reason: '${result.failure} ${result.message}',
      );
      expect(progress.first, split);
      expect(progress.last, body.length);
      expect(transport.requestHeaders.single['range'], 'bytes=$split-');
    });

    test('restarts from zero on a 200 and falls back across sources', () async {
      final body = assetBytesFor(update, asset);
      files.files[partPath] = [9, 9];
      final brokenUri = updateMirrorUri('https://mirror.example/', directUri);
      final transport = FakeUpdateTransport()
        ..reply(brokenUri, statusCode: 500)
        ..reply(directUri, body: body);
      final result = await downloader(transport).download(
        target: target,
        urls: [brokenUri, directUri],
        onProgress: (_, _) {},
        cancel: UpdateCancelToken(),
      );
      expect(result.status, DownloadStatus.completed);
      expect(files.files[updateCachePath(target)], body);
    });

    test('rejects invalid 206 ranges and malformed content ranges', () async {
      final body = assetBytesFor(update, asset);
      files.files[partPath] = body.sublist(0, 5);
      final transport = FakeUpdateTransport()
        ..reply(
          directUri,
          statusCode: 206,
          headers: {
            'content-range': 'bytes 6-${body.length - 1}/${body.length}',
          },
          body: body.sublist(6),
        );
      final result =
          await downloader(
            transport,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(result.status, DownloadStatus.failed);
      expect(result.failure, UpdateFailure.integrity);
      expect(files.files.containsKey(partPath), isFalse);

      files.files[partPath] = body.sublist(0, 5);
      final malformed = FakeUpdateTransport()
        ..reply(
          directUri,
          statusCode: 206,
          headers: {'content-range': 'bytes nope'},
          body: body.sublist(5),
        );
      final second =
          await downloader(
            malformed,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(second.failure, UpdateFailure.integrity);
      expect(files.files.containsKey(partPath), isFalse);

      files.files[partPath] = body.sublist(0, 5);
      final missingHeader = FakeUpdateTransport()
        ..reply(directUri, statusCode: 206, body: body.sublist(5));
      final third =
          await downloader(
            missingHeader,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(third.failure, UpdateFailure.integrity);
    });

    test('handles 416 with matching or mismatched local data', () async {
      final body = assetBytesFor(update, asset);
      files.files[partPath] = body;
      final transport = FakeUpdateTransport()
        ..reply(directUri, statusCode: 416);
      final ok = await downloader(transport).download(
        target: target,
        urls: [directUri],
        onProgress: (_, _) {},
        cancel: UpdateCancelToken(),
      );
      expect(ok.status, DownloadStatus.completed);
      expect(files.files.containsKey(partPath), isFalse);

      files.files.remove(updateCachePath(target));
      files.files[partPath] = [1, 2, 3];
      final bad = FakeUpdateTransport()..reply(directUri, statusCode: 416);
      final result =
          await downloader(
            bad,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(result.failure, UpdateFailure.integrity);
      expect(files.files.containsKey(partPath), isFalse);
    });

    test(
      'deletes a package whose digest does not match the manifest',
      () async {
        final body = assetBytesFor(update, asset);
        final wrong = List<int>.filled(body.length, 7);
        final transport = FakeUpdateTransport()..reply(directUri, body: wrong);
        final result =
            await downloader(
              transport,
              config: const UpdateDownloadConfig(maxRounds: 1),
            ).download(
              target: target,
              urls: [directUri],
              onProgress: (_, _) {},
              cancel: UpdateCancelToken(),
            );
        expect(result.failure, UpdateFailure.integrity);
        expect(files.files.containsKey(partPath), isFalse);
        expect(files.files.containsKey(updateCachePath(target)), isFalse);
      },
    );

    test('rejects oversized bodies, short bodies and HTTP errors', () async {
      final body = assetBytesFor(update, asset);
      final oversized = FakeUpdateTransport()
        ..reply(directUri, body: [...body, 1]);
      final over =
          await downloader(
            oversized,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(over.failure, UpdateFailure.integrity);

      final short = FakeUpdateTransport()
        ..reply(directUri, body: body.sublist(1));
      final truncated =
          await downloader(
            short,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(truncated.failure, UpdateFailure.offline);
      expect(files.files[partPath], body.sublist(1));

      final missing = FakeUpdateTransport();
      final notFound =
          await downloader(
            missing,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(notFound.failure, UpdateFailure.unsupported);

      final serverError = FakeUpdateTransport()
        ..reply(directUri, statusCode: 503);
      final http =
          await downloader(
            serverError,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(http.failure, UpdateFailure.http);

      final noSources = await downloader(FakeUpdateTransport()).download(
        target: target,
        urls: const [],
        onProgress: (_, _) {},
        cancel: UpdateCancelToken(),
      );
      expect(noSources.failure, UpdateFailure.unsupported);
    });

    test(
      'cancellation stops transfer, keeps the part and ignores late chunks',
      () async {
        final body = assetBytesFor(update, asset);
        final controller = StreamController<List<int>>();
        final transport = FakeUpdateTransport()
          ..reply(directUri, stream: controller.stream);
        final token = UpdateCancelToken();
        final future = downloader(transport).download(
          target: target,
          urls: [directUri],
          onProgress: (_, _) {},
          cancel: token,
        );
        controller.add(body.sublist(0, 4));
        await Future<void>.delayed(Duration.zero);
        token.cancel();
        final result = await future;
        expect(result.status, DownloadStatus.cancelled);
        expect(files.files[partPath], body.sublist(0, 4));
        await controller.close();

        token.cancel();
        final preCancelled = await downloader(FakeUpdateTransport()).download(
          target: target,
          urls: [directUri],
          onProgress: (_, _) {},
          cancel: token,
        );
        expect(preCancelled.status, DownloadStatus.cancelled);
      },
    );

    test('maps timeouts, stream errors and disk errors', () async {
      final timeoutTransport = FakeUpdateTransport()
        ..reply(directUri, body: [1], delay: const Duration(milliseconds: 50));
      final timedOut =
          await downloader(
            timeoutTransport,
            config: const UpdateDownloadConfig(
              maxRounds: 1,
              requestTimeout: Duration(milliseconds: 1),
            ),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(timedOut.failure, UpdateFailure.timeout);

      final failingStream = StreamController<List<int>>();
      addTearDown(failingStream.close);
      final streamTransport = FakeUpdateTransport()
        ..reply(directUri, stream: failingStream.stream);
      final streamFuture =
          downloader(
            streamTransport,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      failingStream.addError(StateError('socket'));
      final network = await streamFuture;
      expect(network.failure, UpdateFailure.offline);

      files.failWrites = true;
      final disk =
          await downloader(
            FakeUpdateTransport()..reply(directUri, body: [1, 2]),
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(disk.failure, UpdateFailure.disk);
    });

    test('verifies stored assets and removes oversized parts', () async {
      expect(
        await verifyStoredAsset(
          files: files,
          relativePath: 'none',
          size: 1,
          sha256: 'x',
        ),
        isFalse,
      );
      final body = assetBytesFor(update, asset);
      files.files[updateCachePath(target)] = body;
      expect(
        await verifyStoredAsset(
          files: files,
          relativePath: updateCachePath(target),
          size: asset.size,
          sha256: asset.sha256,
        ),
        isTrue,
      );
      files.files.remove(updateCachePath(target));
      files.files[partPath] = List<int>.filled(asset.size + 5, 1);
      final transport = FakeUpdateTransport()..reply(directUri, body: body);
      final result = await downloader(transport).download(
        target: target,
        urls: [directUri],
        onProgress: (_, _) {},
        cancel: UpdateCancelToken(),
      );
      expect(result.status, DownloadStatus.completed);
      expect(files.files[updateCachePath(target)], body);
    });

    test('restarts a part whose stored length cannot be read', () async {
      final store = _ThrowingLengthStore();
      final body = assetBytesFor(update, asset);
      final transport = FakeUpdateTransport()..reply(directUri, body: body);
      final result =
          await UpdateDownloader(
            files: store,
            transport: transport,
            appVersion: '0.4.0',
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(result.status, DownloadStatus.completed);
      expect(store.files[updateCachePath(target)], body);
    });

    test('deletes the part when a transfer raises a format error', () async {
      final errors = StreamController<List<int>>();
      addTearDown(errors.close);
      final transport = FakeUpdateTransport()
        ..reply(directUri, stream: errors.stream);
      final future =
          downloader(
            transport,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      errors.addError(const FormatException('bad range'));
      final result = await future;
      expect(result.status, DownloadStatus.failed);
      expect(result.failure, UpdateFailure.format);
      expect(files.files.containsKey(partPath), isFalse);
    });

    test('rejects a 206 body that disagrees with its content range', () async {
      final body = assetBytesFor(update, asset);
      final split = body.length ~/ 2;
      files.files[partPath] = body.sublist(0, split);
      final transport = FakeUpdateTransport()
        ..reply(
          directUri,
          statusCode: 206,
          headers: {
            'content-range': 'bytes $split-${body.length - 1}/${body.length}',
          },
          body: body.sublist(split, body.length - 1),
        );
      final result =
          await downloader(
            transport,
            config: const UpdateDownloadConfig(maxRounds: 1),
          ).download(
            target: target,
            urls: [directUri],
            onProgress: (_, _) {},
            cancel: UpdateCancelToken(),
          );
      expect(result.failure, UpdateFailure.integrity);
      expect(files.files.containsKey(partPath), isFalse);
    });

    test('cancel tokens and streams handle the pre-cancelled state', () async {
      final token = UpdateCancelToken();
      var notifications = 0;
      token
        ..onCancel(() => notifications++)
        ..cancel()
        ..cancel();
      expect(notifications, 1);
      token.onCancel(() => notifications++);
      expect(notifications, 2);
      await expectLater(
        cancellableStream(Stream<List<int>>.value(const [1]), token).toList(),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('install model', () {
    const windowsHost = HostFacts(
      platform: UpdatePlatform.windows,
      arch: UpdateArch.x64,
      executablePath:
          r'C:\Users\me\AppData\Local\Programs\SSB_Runner\ssb_runner.exe',
    );
    const linuxHost = HostFacts(
      platform: UpdatePlatform.linux,
      arch: UpdateArch.x64,
      executablePath: '/opt/ssb_runner/ssb_runner',
    );
    const macHost = HostFacts(
      platform: UpdatePlatform.macos,
      arch: UpdateArch.arm64,
      executablePath: '/Applications/SSB Runner.app/Contents/MacOS/ssb_runner',
    );

    test('detects every documented install form', () {
      expect(
        detectInstallForm(
          const InstallProfile(
            host: windowsHost,
            signals: InstallSignals(
              innoInstallDir: r'C:\Users\me\AppData\Local\Programs\SSB_Runner',
            ),
          ),
        ),
        InstallForm.windowsInno,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: windowsHost,
            signals: InstallSignals(innoInstallDir: r'D:\Other'),
          ),
        ),
        InstallForm.windowsPortable,
      );
      expect(
        detectInstallForm(
          const InstallProfile(host: windowsHost, signals: InstallSignals()),
        ),
        InstallForm.windowsPortable,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: linuxHost,
            signals: InstallSignals(appImagePath: '/home/me/app.AppImage'),
          ),
        ),
        InstallForm.linuxAppImage,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: linuxHost,
            signals: InstallSignals(
              appImagePath: '/app',
              dpkgOwner: 'ssb-runner',
            ),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: linuxHost,
            signals: InstallSignals(dpkgOwner: 'ssb-runner'),
          ),
        ),
        InstallForm.linuxDeb,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: linuxHost,
            signals: InstallSignals(dpkgOwner: 'other-pkg'),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        detectInstallForm(
          const InstallProfile(host: linuxHost, signals: InstallSignals()),
        ),
        InstallForm.linuxPortable,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: HostFacts(
              platform: UpdatePlatform.windows,
              arch: UpdateArch.arm64,
              executablePath: 'x',
            ),
            signals: InstallSignals(),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: HostFacts(
              platform: UpdatePlatform.linux,
              arch: UpdateArch.arm64,
              executablePath: 'x',
            ),
            signals: InstallSignals(),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        detectInstallForm(
          const InstallProfile(host: macHost, signals: InstallSignals()),
        ),
        InstallForm.macosDmg,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: HostFacts(
              platform: UpdatePlatform.macos,
              arch: UpdateArch.x64,
              executablePath:
                  '/Applications/SSB Runner.app/Contents/MacOS/ssb_runner',
            ),
            signals: InstallSignals(),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        detectInstallForm(
          const InstallProfile(
            host: HostFacts(platform: null, arch: null, executablePath: 'x'),
            signals: InstallSignals(),
          ),
        ),
        InstallForm.unsupported,
      );
      expect(
        installActionFor(InstallForm.windowsInno),
        UpdateInstallAction.installAndRestart,
      );
      expect(
        installActionFor(InstallForm.linuxDeb),
        UpdateInstallAction.openInstaller,
      );
      expect(
        installActionFor(InstallForm.macosDmg),
        UpdateInstallAction.revealDmg,
      );
      expect(
        installActionFor(InstallForm.linuxPortable),
        UpdateInstallAction.revealZip,
      );
      expect(installActionFor(InstallForm.unsupported), isNull);
      expect(assetKeyForForm(InstallForm.windowsInno), windowsInstallerKey);
      expect(assetKeyForForm(InstallForm.unsupported), isNull);
      const profile = InstallProfile(
        host: linuxHost,
        signals: InstallSignals(appImagePath: '/home/me/app.AppImage'),
      );
      expect(installTargetPath(profile), '/home/me/app.AppImage');
      expect(
        installIdentityFor(profile),
        'linuxAppImage:/home/me/app.AppImage',
      );
    });

    test('builds platform helper scripts and commands', () {
      final windows = buildWindowsUpgradeScript((
        pid: 42,
        installerPath: r'C:\tmp\setup.exe',
        executablePath: r'C:\app\ssb_runner.exe',
        logPath: r'C:\tmp\install.log',
        expectedProductVersion: '0.4.0+400003',
      ));
      expect(windows, contains('PID eq 42'));
      expect(windows, contains('/VERYSILENT'));
      expect(windows, contains('/NORESTART'));
      expect(windows, contains('start "" /WAIT'));
      expect(windows, contains('VersionInfo.ProductVersion'));
      expect(windows, contains("'0.4.0+400003'"));
      expect(windows, contains('GEQ 120'));
      expect(windows, contains('IMAGENAME eq ssb_runner.exe'));
      final withoutVersion = buildWindowsUpgradeScript((
        pid: 42,
        installerPath: r'C:\tmp\setup.exe',
        executablePath: r'C:\app\ssb_runner.exe',
        logPath: r'C:\tmp\install.log',
        expectedProductVersion: null,
      ));
      expect(withoutVersion, isNot(contains('ProductVersion')));
      expect(withoutVersion, contains('/VERYSILENT'));
      final appImage = buildAppImageUpgradeScript(
        pid: 7,
        stagedPath: "/home/me/o'brien.new",
        targetPath: '/home/me/app.AppImage',
        backupPath: '/home/me/app.AppImage.bak',
      );
      expect(appImage, contains('kill -0 7'));
      expect(appImage, contains(r"o'\''brien.new"));
      expect(appImage, contains('chmod'));
      expect(upgradeHelperCommand(UpdatePlatform.windows, 'h.cmd'), [
        'cmd.exe',
        '/c',
        'h.cmd',
      ]);
      expect(upgradeHelperCommand(UpdatePlatform.linux, 'h.sh'), [
        '/bin/sh',
        'h.sh',
      ]);
      expect(upgradeHelperCommand(UpdatePlatform.macos, 'h'), isEmpty);
      expect(upgradeHelperCommand(null, 'h'), isEmpty);
    });
  });

  group('runtime state and store', () {
    test('round-trips checkpoints, downloads and pending installs', () async {
      final update = await buildSignedUpdate();
      final proof = CachedProof(
        manifestBase64: base64Encode(update.manifestBytes),
        signatureBase64: base64Encode(update.signatureBytes),
        manifestSha256: update.candidate.manifestSha256,
      );
      final verified = VerifiedChannelState(highestBuild: 500001, proof: proof);
      const schedule = ChannelSchedule(
        lastCheckAt: 100,
        failures: 2,
        lastFailureAt: 200,
      );
      final downloaded = DownloadedRecord(
        target: const ReleaseTarget(
          tag: 'v0.5.0',
          version: '0.5.0',
          buildNumber: 500001,
        ),
        asset: const DownloadedAsset(
          key: 'windows-x64-inno-installer',
          name: 'a.exe',
          size: 10,
          sha256: 'abc',
        ),
        relativePath: 'update/cache/x/a.exe',
        proof: proof,
      );
      final pending = PendingInstallRecord(
        transaction: const InstallTransaction(
          txId: 'tx',
          fromBuild: 400003,
          installIdentity: 'windowsInno:c:/app/app.exe',
          startedAt: 300,
        ),
        target: downloaded.target,
        paths: const InstallPaths(
          targetPath: 'c:/app/app.exe',
          assetPath: 'c:/cache/a.exe',
          manifestSha256: 'sha',
          logPath: 'c:/log.txt',
        ),
        phase: 'launched',
      );
      final state = UpdateRuntimeState(
        channels: {
          'stable': ChannelCheckpoint(verified: verified, schedule: schedule),
        },
        downloaded: downloaded,
        pendingInstall: pending,
      );
      final decoded = UpdateRuntimeState.decode(state.encode());
      expect(decoded.checkpoint('stable').verified!.highestBuild, 500001);
      expect(decoded.checkpoint('stable').schedule.failures, 2);
      expect(decoded.downloaded!.asset.name, 'a.exe');
      expect(decoded.pendingInstall!.paths.logPath, 'c:/log.txt');
      expect(decoded.checkpoint('missing').verified, isNull);
      expect(UpdateRuntimeState.decode(null).channels, isEmpty);
      expect(UpdateRuntimeState.decode('not json').channels, isEmpty);
      expect(UpdateRuntimeState.decode('{}').channels, isEmpty);
      final malformed = UpdateRuntimeState.fromJson(<String, Object?>{
        'channels': <String, Object?>{
          'stable': <String, Object?>{
            'verified': 'bad',
            'lastCheckAt': -1,
            'failures': 'x',
          },
        },
        'downloaded': <String, Object?>{'target': 1},
        'pendingInstall': <String, Object?>{'transaction': <String, Object?>{}},
      });
      expect(malformed.checkpoint('stable').schedule.lastCheckAt, 0);
      expect(malformed.downloaded, isNull);
      expect(malformed.pendingInstall, isNull);
      expect(ChannelCheckpoint.fromJson('x').verified, isNull);
      expect(ChannelCheckpoint.fromJson(null).schedule.failures, 0);
      expect(
        const ChannelCheckpoint()
            .withSchedule(const ChannelSchedule())
            .schedule,
        const ChannelSchedule(),
      );
      expect(
        const ChannelCheckpoint().withVerified(verified).verified!.highestBuild,
        500001,
      );
      final cleared = state.withDownloaded(null).withPendingInstall(null);
      expect(cleared.downloaded, isNull);
      expect(cleared.pendingInstall, isNull);
      // Malformed nested records return null individually.
      expect(DownloadedRecord.fromJson('x'), isNull);
      expect(ReleaseTarget.fromJson({'tag': 1}), isNull);
      expect(DownloadedAsset.fromJson({'key': 1}), isNull);
      expect(InstallTransaction.fromJson({'txId': 1}), isNull);
      expect(InstallPaths.fromJson({'targetPath': 1}), isNull);
      expect(PendingInstallRecord.fromJson({'transaction': 1}), isNull);
      expect(
        PendingInstallRecord.fromJson({
          'transaction': pending.transaction.toJson(),
          'target': downloaded.target.toJson(),
          'paths': pending.paths.toJson(),
          'phase': 1,
        }),
        isNull,
      );
      expect(
        InstallPaths.fromJson({
          'targetPath': 'a',
          'assetPath': 'b',
          'manifestSha256': 'c',
        })!.logPath,
        isNull,
      );
    });

    test('state store loads defaults and saves atomically', () async {
      final files = MemoryFileStore();
      final store = UpdateStateStore(files);
      expect((await store.load()).channels, isEmpty);
      await store.save(
        const UpdateRuntimeState(channels: {'stable': ChannelCheckpoint()}),
      );
      expect(files.files.containsKey(UpdateStateStore.statePath), isTrue);
      final loaded = await store.load();
      expect(loaded.channels.containsKey('stable'), isTrue);
      files.failWrites = true;
      await expectLater(
        store.save(const UpdateRuntimeState()),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('native platform adapters', () {
    test('parses install probe outputs and probes each platform', () async {
      expect(
        parseInnoInstallLocation(
          'HKEY_CURRENT_USER\\...\r\n    InstallLocation    REG_SZ    C:\\Apps\\SSB\r\n',
        ),
        r'C:\Apps\SSB',
      );
      expect(parseInnoInstallLocation('no value'), isNull);
      expect(
        parseDpkgOwner('ssb-runner: /opt/ssb_runner/ssb_runner\n'),
        'ssb-runner',
      );
      expect(parseDpkgOwner('diversion by x\n'), isNull);
      expect(parseDpkgOwner(''), isNull);
      expect(platformFromOperatingSystem('linux'), UpdatePlatform.linux);
      expect(platformFromOperatingSystem('windows'), UpdatePlatform.windows);
      expect(platformFromOperatingSystem('macos'), UpdatePlatform.macos);
      expect(platformFromOperatingSystem('fuchsia'), isNull);
      expect(archFromAbi('linux_x64'), UpdateArch.x64);
      expect(archFromAbi('linux_arm64'), UpdateArch.arm64);
      expect(archFromAbi('macos_arm64'), UpdateArch.arm64);
      expect(archFromAbi('macos_x64'), UpdateArch.x64);
      expect(archFromAbi('fuchsia_riscv64'), isNull);

      Future<ProcessResult> okRun(String cmd, List<String> args) async {
        if (cmd == 'reg') {
          return ProcessResult(
            0,
            0,
            r'InstallLocation    REG_SZ    C:\SSB',
            '',
          );
        }
        return ProcessResult(
          0,
          0,
          'ssb-runner: /opt/ssb_runner/ssb_runner',
          '',
        );
      }

      expect(
        (await probeInstallSignals(
          platform: UpdatePlatform.windows,
          executablePath: 'x',
          environment: const {},
          run: okRun,
        )).innoInstallDir,
        r'C:\SSB',
      );
      final linux = await probeInstallSignals(
        platform: UpdatePlatform.linux,
        executablePath: '/opt/ssb_runner/ssb_runner',
        environment: const {'APPIMAGE': '/home/me/app.AppImage'},
        run: okRun,
      );
      expect(linux.appImagePath, '/home/me/app.AppImage');
      expect(linux.dpkgOwner, 'ssb-runner');
      final mac = await probeInstallSignals(
        platform: UpdatePlatform.macos,
        executablePath: 'x',
        environment: const {},
        run: okRun,
      );
      expect(mac.appImagePath, isNull);
      expect(mac.dpkgOwner, isNull);

      Future<ProcessResult> failRun(String cmd, List<String> args) async =>
          ProcessResult(0, 1, '', 'err');
      expect(
        (await probeInstallSignals(
          platform: UpdatePlatform.windows,
          executablePath: 'x',
          environment: const {},
          run: failRun,
        )).innoInstallDir,
        isNull,
      );
      expect(
        (await probeInstallSignals(
          platform: UpdatePlatform.linux,
          executablePath: 'x',
          environment: const {},
          run: failRun,
        )).dpkgOwner,
        isNull,
      );
      Future<ProcessResult> throwRun(String cmd, List<String> args) async =>
          throw StateError('missing binary');
      expect(
        (await probeInstallSignals(
          platform: UpdatePlatform.windows,
          executablePath: 'x',
          environment: const {},
          run: throwRun,
        )).innoInstallDir,
        isNull,
      );
      expect(
        (await probeInstallSignals(
          platform: UpdatePlatform.linux,
          executablePath: 'x',
          environment: const {},
          run: throwRun,
        )).dpkgOwner,
        isNull,
      );
    });

    test('native host actions route platform commands through ports', () async {
      final starts = <List<String>>[];
      final copies = <List<String>>[];
      final exits = <int>[];
      final ports = HostProcessPorts(
        start: (exe, args) async {
          starts.add([exe, ...args]);
          return true;
        },
        copy: (from, to, modeSource) async {
          copies.add([from, to, modeSource]);
          return true;
        },
        exit: HostExitPorts(resolveWindow: () => null, exitProcess: exits.add),
      );
      for (final platform in [
        UpdatePlatform.windows,
        UpdatePlatform.linux,
        UpdatePlatform.macos,
        null,
      ]) {
        final actions = NativeUpdateHostActions(
          platform: platform,
          ports: ports,
        );
        await actions.openReleasePage(Uri.parse('https://example.com/r'));
        await actions.revealFile('/tmp/a b.zip');
        await actions.openInstaller('/tmp/setup.deb');
        await actions.runDetached(const ['cmd', '/c', 'x']);
        await actions.requestAppExit();
        expect(actions.processId, pid);
      }
      expect(starts.any((c) => c.first == 'explorer.exe'), isTrue);
      expect(starts.any((c) => c.first == 'xdg-open'), isTrue);
      expect(starts.any((c) => c.first == 'open'), isTrue);
      expect(
        starts.where((c) => c.first == 'open').any((c) => c.contains('-R')),
        isTrue,
      );
      expect(exits, hasLength(4));

      final mac = NativeUpdateHostActions(
        platform: UpdatePlatform.macos,
        ports: ports,
      );
      expect(await mac.openReleasePage(Uri.parse('http://insecure')), isFalse);
      expect(await mac.runDetached(const []), isFalse);
      final staged = await mac.stageAppImage(
        sourcePath: '/src/AppImage',
        targetPath: '/target/AppImage',
      );
      expect(staged, startsWith('/target/AppImage.new-'));
      expect(copies.last.sublist(0, 2), ['/src/AppImage', staged]);

      final failingPorts = HostProcessPorts(
        start: (exe, args) async => false,
        copy: (from, to, modeSource) async => false,
        exit: HostExitPorts(resolveWindow: () => null, exitProcess: (_) {}),
        run: (exe, args) async => ProcessResult(0, 1, '', ''),
      );
      final failing = NativeUpdateHostActions(
        platform: UpdatePlatform.linux,
        ports: failingPorts,
      );
      expect(
        await failing.openReleasePage(Uri.parse('https://x.test')),
        isFalse,
      );
      expect(await failing.revealFile('/tmp/a'), isFalse);
      expect(await failing.openInstaller('/tmp/a.deb'), isFalse);
      expect(
        await failing.stageAppImage(sourcePath: 'a', targetPath: 'b'),
        isNull,
      );
      expect(await failing.runDetached(const ['a']), isFalse);
      expect(await failing.openReleasePage(Uri.parse('http://x')), isFalse);
    });

    test('native host actions with empty command returns false', () async {
      final actions = NativeUpdateHostActions(
        platform: UpdatePlatform.linux,
        ports: HostProcessPorts(
          start: (exe, args) async => true,
          copy: (from, to, mode) async => true,
          exit: HostExitPorts(resolveWindow: () => null, exitProcess: (_) {}),
          run: (exe, args) async => ProcessResult(0, 0, '', ''),
        ),
      );
      expect(await actions.runDetached(const []), isFalse);
      expect(await actions.openInstaller('/tmp/x.deb'), isTrue);
      expect(await actions.revealFile('/tmp/x'), isTrue);
    });

    test(
      'io file store supports atomic writes, append, rename and errors',
      () async {
        final root = Directory.systemTemp.createTempSync('ssb_io_store');
        addTearDown(() => root.deleteSync(recursive: true));
        final store = IoUpdateFileStore(root.path);
        expect(await store.length('missing'), 0);
        expect(await store.readText('missing'), isNull);
        await store.writeTextAtomic('nested/a.txt', 'one');
        expect(await store.readText('nested/a.txt'), 'one');
        expect(await store.length('nested/a.txt'), 3);
        await store.writeTextAtomic('nested/a.txt', 'two');
        expect(await store.readText('nested/a.txt'), 'two');
        final sink = await store.openWrite('bin/a.bin', append: false);
        await sink.write([1, 2]);
        await sink.close();
        await sink.close();
        final append = await store.openWrite('bin/a.bin', append: true);
        await append.write([3]);
        await append.close();
        expect(await store.length('bin/a.bin'), 3);
        expect(store.absolutePath('bin/a.bin'), contains('a.bin'));
        final bytes = await (await store.openRead('bin/a.bin'))
            .expand((c) => c)
            .toList();
        expect(bytes, [1, 2, 3]);
        await store.rename('bin/a.bin', 'bin/b.bin');
        expect(await store.length('bin/b.bin'), 3);
        await store.writeTextAtomic('bin/c.bin.x', 'tmp');
        await store.rename('bin/b.bin', 'bin/c.bin.x');
        await store.rename('bin/c.bin.x', 'bin/b.bin');
        await store.delete('nested/a.txt');
        await store.delete('nested/a.txt');
        await expectLater(
          store.openRead('none'),
          throwsA(isA<UpdateException>()),
        );
        // Writing through a path blocked by a directory reports a disk failure.
        Directory('${root.path}/blocked').createSync();
        await expectLater(
          store.writeTextAtomic('blocked', 'x'),
          throwsA(isA<UpdateException>()),
        );
        await expectLater(
          store.rename('missing-src', 'x'),
          throwsA(isA<UpdateException>()),
        );
      },
    );

    test(
      'io file store recovers renamed targets and maps sink errors',
      () async {
        final root = Directory.systemTemp.createTempSync('ssb_io_seams');
        addTearDown(() => root.deleteSync(recursive: true));
        var failRename = true;
        final store = IoUpdateFileStore(
          root.path,
          renameFile: (temp, target) {
            if (failRename && target.existsSync()) {
              failRename = false;
              throw FileSystemException('locked', target.path);
            }
            return temp.rename(target.path);
          },
        );
        await store.writeTextAtomic('nested/a.txt', 'one');
        await store.writeTextAtomic('nested/a.txt', 'two');
        expect(await store.readText('nested/a.txt'), 'two');

        final flushFailing = IoUpdateFileStore(
          root.path,
          openSink: (file, mode) => _FailingSink(failFlush: true),
        );
        final flushSink = await flushFailing.openWrite('a.bin', append: false);
        await expectLater(
          flushSink.write([1]),
          throwsA(
            isA<UpdateException>().having(
              (error) => error.failure,
              'failure',
              UpdateFailure.disk,
            ),
          ),
        );
        await flushSink.close();

        final closeFailing = IoUpdateFileStore(
          root.path,
          openSink: (file, mode) => _FailingSink(failClose: true),
        );
        final closeSink = await closeFailing.openWrite('b.bin', append: false);
        await closeSink.write([1]);
        await expectLater(
          closeSink.close(),
          throwsA(
            isA<UpdateException>().having(
              (error) => error.failure,
              'failure',
              UpdateFailure.disk,
            ),
          ),
        );
      },
    );
  });
}

class _ThrowingLengthStore extends MemoryFileStore {
  bool failNextPartLength = true;

  @override
  Future<int> length(String relativePath) async {
    if (failNextPartLength && relativePath.endsWith('.part')) {
      failNextPartLength = false;
      throw StateError('unreadable part length');
    }
    return await super.length(relativePath);
  }
}

class _FailingSink implements IOSink {
  new({this.failFlush = false, this.failClose = false});

  final bool failFlush;
  final bool failClose;

  @override
  void add(List<int> data) {}

  @override
  Future<void> flush() async {
    if (failFlush) {
      throw const FileSystemException('flush failed');
    }
  }

  @override
  Future<void> close() async {
    if (failClose) {
      throw const FileSystemException('close failed');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<int> assetBytesFor(SignedUpdate update, UpdateAsset asset) =>
    update.assetBytes[asset.name]!;
