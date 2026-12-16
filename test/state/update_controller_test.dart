import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/app_boot_providers.dart';
import 'package:ssb_runner/state/contest/contest_core_providers.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/riverpod_test_harness.dart';
import '../helpers/update_fakes.dart';

class Harness {
  new(this.container)
    : settings = container.read(appSettingsProvider),
      transport = container.read(_testTransportProvider),
      files = container.read(_testFilesProvider),
      actions = container.read(_testActionsProvider),
      now = container.read(_testNowProvider),
      barrierCalls = container.read(_testBarrierCallsProvider),
      installed = container.read(updateInstalledProvider),
      profile = container.read(_testProfileProvider);

  final ProviderContainer container;
  final AppSettings settings;
  final FakeUpdateTransport transport;
  final MemoryFileStore files;
  final FakeHostActions actions;
  final List<int> now;
  final List<int> barrierCalls;
  final InstalledRelease installed;
  final InstallProfile profile;

  UpdateController get controller =>
      container.read(updateControllerProvider.notifier);

  UpdateUiState get state => container.read(updateControllerProvider);
}

final _testTransportProvider = Provider<FakeUpdateTransport>(
  (ref) => throw StateError('unset'),
);
final _testFilesProvider = Provider<MemoryFileStore>(
  (ref) => throw StateError('unset'),
);
final _testActionsProvider = Provider<FakeHostActions>(
  (ref) => throw StateError('unset'),
);
final _testNowProvider = Provider<List<int>>(
  (ref) => throw StateError('unset'),
);
final _testBarrierCallsProvider = Provider<List<int>>(
  (ref) => throw StateError('unset'),
);
final _testProfileProvider = Provider<InstallProfile>(
  (ref) => throw StateError('unset'),
);

InstallProfile windowsProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.windows,
    arch: UpdateArch.x64,
    executablePath:
        r'C:\Users\me\AppData\Local\Programs\SSB_Runner\ssb_runner.exe',
  ),
  signals: InstallSignals(
    innoInstallDir: r'C:\Users\me\AppData\Local\Programs\SSB_Runner',
  ),
);

InstallProfile macProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.macos,
    arch: UpdateArch.x64,
    executablePath: '/Applications/SSB Runner.app/Contents/MacOS/ssb_runner',
  ),
  signals: InstallSignals(),
);

InstallProfile linuxDebProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.linux,
    arch: UpdateArch.x64,
    executablePath: '/opt/ssb_runner/ssb_runner',
  ),
  signals: InstallSignals(dpkgOwner: 'ssb-runner'),
);

InstallProfile linuxAppImageProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.linux,
    arch: UpdateArch.x64,
    executablePath: '/opt/ssb_runner/ssb_runner',
  ),
  signals: InstallSignals(appImagePath: '/home/me/SSB_Runner.AppImage'),
);

Future<Harness> createHarness({
  InstallProfile profile = const InstallProfile(
    host: HostFacts(
      platform: UpdatePlatform.windows,
      arch: UpdateArch.x64,
      executablePath:
          r'C:\Users\me\AppData\Local\Programs\SSB_Runner\ssb_runner.exe',
    ),
    signals: InstallSignals(),
  ),
  InstalledRelease? installedRelease,
  SignedUpdate? update,
  FakeUpdateTransport? transport,
  MemoryFileStore? files,
  FakeHostActions? actions,
  bool barrierResult = true,
  List<Override> extraOverrides = const [],
  int nowMs = 1000000,
  AppSettings? settings,
  bool dispose = true,
  bool noPlatformServices = false,
  Future<bool> Function()? barrierOverride,
  UpdatePlatformServices? services,
}) async {
  if (settings == null) {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  }
  final resolvedSettings =
      settings ??
      AppSettings(
        prefs: await SharedPreferencesWithCache.create(
          cacheOptions: const SharedPreferencesWithCacheOptions(),
        ),
      );
  final resolvedTransport = transport ?? FakeUpdateTransport();
  final resolvedFiles = files ?? MemoryFileStore();
  final resolvedActions = actions ?? FakeHostActions();
  final release = update ?? await buildSignedUpdate();
  final now = [nowMs];
  final barrierCalls = <int>[];
  final resolvedInstalled =
      installedRelease ??
      const InstalledRelease(version: null, buildNumber: null);
  final resolvedServices =
      services ??
      UpdatePlatformServices(
        transport: resolvedTransport,
        files: resolvedFiles,
        profile: profile,
        actions: resolvedActions,
      );
  final container = createTestContainer(
    overrides: [
      appSettingsProvider.overrideWithValue(resolvedSettings),
      updatePlatformServicesProvider.overrideWith(
        (ref) async => noPlatformServices ? null : resolvedServices,
      ),
      updateInstalledProvider.overrideWithValue(resolvedInstalled),
      updateClockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(now.first, isUtc: true),
      ),
      updateTrustedKeysProvider.overrideWithValue([release.trustedKey]),
      updateSessionBarrierProvider.overrideWithValue(
        barrierOverride ??
            (() async {
              barrierCalls.add(1);
              return barrierResult;
            }),
      ),
      _testTransportProvider.overrideWithValue(resolvedTransport),
      _testFilesProvider.overrideWithValue(resolvedFiles),
      _testActionsProvider.overrideWithValue(resolvedActions),
      _testNowProvider.overrideWithValue(now),
      _testBarrierCallsProvider.overrideWithValue(barrierCalls),
      _testProfileProvider.overrideWithValue(profile),
      ...extraOverrides,
    ],
  );
  if (dispose) {
    addTearDown(container.dispose);
  }
  return Harness(container);
}

final InstalledRelease defaultInstalled = InstalledRelease(
  version: parseCoreVersion('0.4.0'),
  buildNumber: 400003,
);

void registerCheck(
  FakeUpdateTransport transport,
  SignedUpdate update, {
  String? atom,
}) {
  transport
    ..reply(updateReleasesAtomUri(), body: utf8.encode(atom ?? sampleAtom))
    ..reply(
      updateLatestReleaseApiUri(),
      body: utf8.encode('{"tag_name":"${update.manifest.tag}"}'),
    );
  registerRelease(transport, update);
}

int packageRequests(FakeUpdateTransport transport) => transport.countWhere((
  uri,
) {
  if (!uri.path.contains('/releases/download/')) {
    return false;
  }
  final name = uri.pathSegments.last;
  return name != 'update-manifest.json' && name != 'update-manifest.json.sig';
});

Future<void> waitForPhase(
  Harness harness,
  UpdatePhase phase, {
  int cycles = 400,
}) async {
  for (var i = 0; i < cycles; i++) {
    if (harness.state.phase == phase) {
      return;
    }
    await Future<void>.delayed(Duration.zero);
  }
  fail(
    'waiting for $phase saw ${harness.state.phase} failure=${harness.state.transfer.failure} files=${harness.files.files.keys.toList()} reqs=${harness.transport.requests.map((u) => u.toString()).where((u) => u.contains('/download/')).toList()}',
  );
}

String atomFor(Iterable<String> tags) {
  final entries = tags
      .map(
        (tag) =>
            '<entry><id>tag:github.com,2008:Repository/1/$tag</id></entry>',
      )
      .join();
  return '<feed>$entries</feed>';
}

class _ProfileHolder {
  new(this.value);

  InstallProfile value;
}

class _MutableProfileServices extends UpdatePlatformServices {
  new({
    required super.transport,
    required super.files,
    required super.profile,
    required super.actions,
    required this.holder,
  });

  final _ProfileHolder holder;

  @override
  InstallProfile get profile => holder.value;
}

class _BarrierManager extends ContestManager {
  new({required super.contestDataManager});

  int barrierCalls = 0;

  @override
  Future<bool> stopForUpdateInstall({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    barrierCalls++;
    return true;
  }
}

class _CorruptFinalStore extends MemoryFileStore {
  new(this.spoiledName);

  final String spoiledName;
  bool spoil = true;

  @override
  Future<Stream<List<int>>> openRead(String relativePath) async {
    if (spoil && relativePath.endsWith(spoiledName)) {
      return Stream<List<int>>.value(const [1, 2, 3]);
    }
    return await super.openRead(relativePath);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'start, manual check, download and ready flow keeps assets untouched',
    () async {
      final release = await buildSignedUpdate();
      final harness = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, release);

      await harness.controller.start();
      await harness.controller.start();
      expect(harness.state.phase, UpdatePhase.idle);
      expect(harness.state.prefs.channel, UpdateChannel.stable);
      expect(harness.state.check.lastCheckAt, 0);

      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');
      expect(harness.state.offer.asset!.name, contains('-windows-setup.exe'));
      expect(harness.state.check.lastCheckAt, 1000000);
      expect(harness.state.check.lastFailure, isNull);
      expect(packageRequests(harness.transport), 0);
      harness.controller
        ..startDownload()
        ..startDownload();
      expect(harness.state.phase, UpdatePhase.downloading);
      await waitForPhase(harness, UpdatePhase.ready);
      expect(harness.state.phase, UpdatePhase.ready);
      expect(
        harness.state.offer.ready!.action,
        UpdateInstallAction.installAndRestart,
      );
      expect(harness.state.offer.ready!.form, InstallForm.windowsInno);
      final asset = release.manifest.assetFor(windowsInstallerKey)!;
      final target = DownloadTarget(
        target: ReleaseTarget(
          tag: release.manifest.tag,
          version: release.manifest.version,
          buildNumber: release.manifest.buildNumber,
        ),
        asset: asset,
        manifestSha256: release.candidate.manifestSha256,
      );
      final relative = updateCachePath(target);
      expect(harness.files.files[relative], release.assetBytes[asset.name]);
      expect(packageRequests(harness.transport), 1);

      harness.controller.startDownload();
      expect(harness.state.phase, UpdatePhase.ready);
      expect(packageRequests(harness.transport), 1);

      final installed = await harness.controller.install();
      expect(installed, isTrue);
      expect(harness.barrierCalls, hasLength(1));
      expect(harness.actions.exitCalls, 1);
      expect(harness.actions.commands, hasLength(1));
      expect(harness.actions.commands.single.first, 'cmd.exe');
      expect(harness.state.phase, UpdatePhase.installing);
      final helper = harness.files.files.entries
          .where((entry) => entry.key.endsWith('.cmd'))
          .single;
      expect(utf8.decode(helper.value), contains('/VERYSILENT'));
      expect(utf8.decode(helper.value), contains('PID eq 4242'));
      final persisted = UpdateRuntimeState.decode(
        await harness.files.readText(UpdateStateStore.statePath),
      );
      expect(persisted.pendingInstall!.target.buildNumber, 500001);
      expect(persisted.downloaded!.asset.name, asset.name);
    },
  );

  test(
    'cancel returns to available and ignores late chunks; failure retries',
    () async {
      final release = await buildSignedUpdate();
      final harness = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, release);
      await harness.controller.start();
      await harness.controller.check(manual: true);
      final asset = release.manifest.assetFor(windowsInstallerKey)!;
      final assetUri = updateReleaseAssetUri(release.manifest.tag, asset.name);
      final streamController = StreamController<List<int>>();
      harness.transport.reply(assetUri, stream: streamController.stream);
      harness.controller.startDownload();
      await Future<void>.delayed(Duration.zero);
      harness.controller.cancelDownload();
      expect(harness.state.phase, UpdatePhase.available);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');
      await streamController.close();
      await Future<void>.delayed(Duration.zero);
      expect(harness.state.phase, UpdatePhase.available);

      harness.transport.reply(assetUri, statusCode: 500);
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.downloadFailed);
      expect(harness.state.phase, UpdatePhase.downloadFailed);
      expect(harness.state.transfer.failure, UpdateFailure.http);

      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      harness.transport.reply(assetUri, body: release.assetBytes[asset.name]!);
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.ready);
      expect(harness.state.phase, UpdatePhase.ready);
    },
  );

  test(
    'channels re-filter cached candidates and switching cancels downloads',
    () async {
      final stable = await buildSignedUpdate();
      final alpha = await buildSignedUpdate(
        tag: 'v0.6.0-alpha01',
        version: '0.6.0',
        buildNumber: 600001,
      );
      final harness = await createHarness(
        profile: macProfile(),
        update: stable,
        installedRelease: defaultInstalled,
      );
      final atom = atomFor(['v0.6.0-alpha01', 'v0.5.0']);
      harness.transport.reply(updateReleasesAtomUri(), body: utf8.encode(atom));
      harness.transport.reply(
        updateLatestReleaseApiUri(),
        body: utf8.encode('{"tag_name":"v0.5.0"}'),
      );
      registerRelease(harness.transport, stable);
      registerRelease(harness.transport, alpha);

      await harness.controller.start();
      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');

      harness.controller.setChannel(UpdateChannel.preview);
      expect(harness.settings.updateChannel, UpdateChannel.preview);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.6.0-alpha01');
      expect(packageRequests(harness.transport), 0);

      final alphaAsset = alpha.manifest.assetFor(macosDmgKey)!;
      final alphaUri = updateReleaseAssetUri(
        alpha.manifest.tag,
        alphaAsset.name,
      );
      final slow = StreamController<List<int>>();
      harness.transport.reply(alphaUri, stream: slow.stream);
      harness.controller.startDownload();
      await Future<void>.delayed(Duration.zero);
      harness.controller.setChannel(UpdateChannel.stable);
      expect(harness.settings.updateChannel, UpdateChannel.stable);
      expect(harness.state.phase, UpdatePhase.available);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');
      await slow.close();
      await Future<void>.delayed(Duration.zero);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');

      harness.transport.reply(
        updateReleaseAssetUri(
          stable.manifest.tag,
          stable.manifest.assetFor(macosDmgKey)!.name,
        ),
        body: stable.assetBytes[stable.manifest.assetFor(macosDmgKey)!.name]!,
      );
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.ready);
      expect(harness.state.phase, UpdatePhase.ready);
      harness.controller.setChannel(UpdateChannel.preview);
      expect(harness.state.phase, UpdatePhase.ready);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');

      final second = await createHarness(
        profile: macProfile(),
        update: alpha,
        installedRelease: defaultInstalled,
      );
      second.transport.reply(updateReleasesAtomUri(), body: utf8.encode(atom));
      second.transport.reply(
        updateLatestReleaseApiUri(),
        body: utf8.encode('{"tag_name":"v0.5.0"}'),
      );
      registerRelease(second.transport, stable);
      registerRelease(second.transport, alpha);
      await second.controller.start();
      await second.controller.check(manual: true);
      second.controller.setChannel(UpdateChannel.preview);
      second.controller.startDownload();
      await waitForPhase(second, UpdatePhase.ready);
      expect(second.state.offer.candidate!.manifest.tag, 'v0.6.0-alpha01');
      second.controller.setChannel(UpdateChannel.stable);
      expect(second.state.phase, UpdatePhase.available);
      expect(second.state.offer.candidate!.manifest.tag, 'v0.5.0');
    },
  );

  test(
    'skipping hides only the skipped version and higher builds re-prompt',
    () async {
      final v1 = await buildSignedUpdate();
      final v2 = await buildSignedUpdate(
        tag: 'v0.5.1',
        version: '0.5.1',
        buildNumber: 501001,
      );
      final harness = await createHarness(
        profile: macProfile(),
        update: v1,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, v1);
      await harness.controller.start();
      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      harness.controller.skipCurrent();
      expect(harness.state.phase, UpdatePhase.skipped);
      expect(harness.settings.updateSkippedTag, 'v0.5.0');
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');

      harness.transport.reply(
        updateReleasesAtomUri(),
        body: utf8.encode(atomFor(['v0.5.1'])),
      );
      harness.transport.reply(
        updateLatestReleaseApiUri(),
        body: utf8.encode('{"tag_name":"v0.5.1"}'),
      );
      registerRelease(harness.transport, v2);
      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.1');
    },
  );

  test('install waits for session barrier and rolls back on failure', () async {
    final release = await buildSignedUpdate();
    final harness = await createHarness(
      profile: windowsProfile(),
      update: release,
      installedRelease: defaultInstalled,
      barrierResult: false,
    );
    registerCheck(harness.transport, release);
    await harness.controller.start();
    await harness.controller.check(manual: true);
    harness.controller.startDownload();
    await waitForPhase(harness, UpdatePhase.ready);
    expect(await harness.controller.install(), isFalse);
    expect(harness.barrierCalls, hasLength(1));
    expect(harness.actions.commands, isEmpty);
    expect(harness.state.phase, UpdatePhase.ready);

    harness.actions.runDetachedResult = false;
    final harness2 = await createHarness(
      profile: windowsProfile(),
      update: release,
      installedRelease: defaultInstalled,
      transport: harness.transport,
      actions: harness.actions,
    );
    registerCheck(harness2.transport, release);
    await harness2.controller.start();
    await harness2.controller.check(manual: true);
    harness2.controller.startDownload();
    await waitForPhase(harness2, UpdatePhase.ready);
    expect(await harness2.controller.install(), isFalse);
    expect(harness2.state.phase, UpdatePhase.ready);
    final persisted = UpdateRuntimeState.decode(
      await harness2.files.readText(UpdateStateStore.statePath),
    );
    expect(persisted.pendingInstall, isNull);
    expect(harness2.actions.exitCalls, 0);

    final asset = release.manifest.assetFor(windowsInstallerKey)!;
    final path = updateCachePath(
      DownloadTarget(
        target: ReleaseTarget(
          tag: release.manifest.tag,
          version: release.manifest.version,
          buildNumber: release.manifest.buildNumber,
        ),
        asset: asset,
        manifestSha256: release.candidate.manifestSha256,
      ),
    );
    harness2.files.files[path] = [9, 9, 9];
    expect(await harness2.controller.install(), isFalse);
    expect(harness2.state.phase, UpdatePhase.checkFailed);
    expect(
      harness2.state.offer.selectionStatus,
      UpdateSelectionStatus.unsupported,
    );
  });

  test(
    'macOS reveal and Linux deb installer prepare without exiting',
    () async {
      final release = await buildSignedUpdate();
      final mac = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(mac.transport, release);
      await mac.controller.start();
      await mac.controller.check(manual: true);
      mac.controller.startDownload();
      await waitForPhase(mac, UpdatePhase.ready);
      expect(mac.state.offer.ready!.action, UpdateInstallAction.revealDmg);
      expect(await mac.controller.install(), isFalse);
      expect(await mac.controller.reveal(), isTrue);
      expect(mac.actions.revealed, hasLength(1));
      expect(mac.state.phase, UpdatePhase.ready);
      final asset = release.manifest.assetFor(macosDmgKey)!;
      final relative = updateCachePath(
        DownloadTarget(
          target: ReleaseTarget(
            tag: release.manifest.tag,
            version: release.manifest.version,
            buildNumber: release.manifest.buildNumber,
          ),
          asset: asset,
          manifestSha256: release.candidate.manifestSha256,
        ),
      );
      mac.files.files[relative] = [1];
      expect(await mac.controller.reveal(), isFalse);

      final deb = await createHarness(
        profile: linuxDebProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(deb.transport, release);
      await deb.controller.start();
      await deb.controller.check(manual: true);
      deb.controller.startDownload();
      await waitForPhase(deb, UpdatePhase.ready);
      expect(deb.state.offer.ready!.action, UpdateInstallAction.openInstaller);
      expect(await deb.controller.install(), isTrue);
      expect(deb.actions.openedInstallers, hasLength(1));
      expect(deb.actions.exitCalls, 0);
      deb.actions.openInstallerResult = false;
      expect(await deb.controller.install(), isFalse);
    },
  );

  test('Linux AppImage stages, writes helper and launches detached', () async {
    final release = await buildSignedUpdate();
    final harness = await createHarness(
      profile: linuxAppImageProfile(),
      update: release,
      installedRelease: defaultInstalled,
    );
    registerCheck(harness.transport, release);
    await harness.controller.start();
    await harness.controller.check(manual: true);
    harness.controller.startDownload();
    await waitForPhase(harness, UpdatePhase.ready);
    final ready = harness.state.offer.ready!;
    expect(ready.action, UpdateInstallAction.installAndRestart);
    expect(ready.form, InstallForm.linuxAppImage);
    expect(harness.actions.staged, isEmpty);
    final installed = await harness.controller.install();
    expect(installed, isTrue);
    expect(
      harness.actions.staged.single.targetPath,
      '/home/me/SSB_Runner.AppImage',
    );
    expect(harness.actions.commands.single.first, '/bin/sh');
    expect(harness.actions.exitCalls, 1);
    final script = harness.files.files.entries
        .where((entry) => entry.key.endsWith('.sh'))
        .single;
    expect(utf8.decode(script.value), contains('kill -0 4242'));
    expect(utf8.decode(script.value), contains('/home/me/SSB_Runner.AppImage'));
    final persisted = UpdateRuntimeState.decode(
      await harness.files.readText(UpdateStateStore.statePath),
    );
    expect(
      persisted.pendingInstall!.paths.targetPath,
      '/home/me/SSB_Runner.AppImage',
    );
    expect(persisted.pendingInstall!.paths.logPath, isNull);

    final second = await createHarness(
      profile: linuxAppImageProfile(),
      update: release,
      installedRelease: defaultInstalled,
      transport: harness.transport,
    );
    registerCheck(second.transport, release);
    await second.controller.start();
    await second.controller.check(manual: true);
    second.controller.startDownload();
    await waitForPhase(second, UpdatePhase.ready);
    second.actions.stagedPath = null;
    expect(await second.controller.install(), isFalse);
    expect(second.state.phase, UpdatePhase.ready);
    expect(second.actions.commands, isEmpty);
  });

  test(
    'restart restores cached offers and reconciles pending installs',
    () async {
      final release = await buildSignedUpdate();
      final first = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(first.transport, release);
      await first.controller.start();
      await first.controller.check(manual: true);
      expect(first.state.phase, UpdatePhase.available);

      final cachedOnly = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: FakeUpdateTransport(),
        files: first.files,
        settings: first.settings,
      );
      await cachedOnly.controller.start();
      expect(cachedOnly.state.phase, UpdatePhase.available);
      expect(cachedOnly.state.offer.candidate!.manifest.tag, 'v0.5.0');

      first.controller.startDownload();
      await waitForPhase(first, UpdatePhase.ready);
      final restartedReady = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: FakeUpdateTransport(),
        files: first.files,
        settings: first.settings,
      );
      await restartedReady.controller.start();
      expect(restartedReady.state.phase, UpdatePhase.ready);
      expect(
        restartedReady.state.offer.ready!.action,
        UpdateInstallAction.installAndRestart,
      );

      expect(await restartedReady.controller.install(), isTrue);
      final failedRestart = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: FakeUpdateTransport(),
        files: first.files,
        settings: first.settings,
      );
      await failedRestart.controller.start();
      expect(
        failedRestart.state.check.startupOutcome,
        UpdateStartupOutcome.failed,
      );
      expect(failedRestart.state.phase, UpdatePhase.ready);
      failedRestart.controller.consumeStartupOutcome();
      expect(
        failedRestart.state.check.startupOutcome,
        UpdateStartupOutcome.none,
      );
      expect(await failedRestart.controller.install(), isTrue);
      expect(failedRestart.actions.exitCalls, 1);

      final succeeded = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: InstalledRelease(
          version: parseCoreVersion('0.5.0'),
          buildNumber: 500001,
        ),
        transport: FakeUpdateTransport(),
        files: first.files,
        settings: first.settings,
      );
      await succeeded.controller.start();
      expect(
        succeeded.state.check.startupOutcome,
        UpdateStartupOutcome.succeeded,
      );
      final persisted = UpdateRuntimeState.decode(
        await succeeded.files.readText(UpdateStateStore.statePath),
      );
      expect(persisted.pendingInstall, isNull);
      expect(persisted.downloaded, isNull);
      expect(
        succeeded.files.files.keys.where(
          (key) => key.contains('windows-setup.exe'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'preferences, release page, throttling and startup failure paths',
    () async {
      final release = await buildSignedUpdate();
      final harness = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      await harness.controller.start();
      expect(await harness.controller.openReleasePage(), isTrue);
      expect(
        harness.actions.openedReleases.single.toString(),
        'https://github.com/SSBContestRunner/ssb_runner/releases',
      );
      harness.controller.setAutoCheck(value: false);
      harness.controller.setAutoCheck(value: false);
      harness.controller.setCustomMirror('http://insecure');
      harness.controller.setCustomMirror('https://mirror.example/');
      expect(harness.settings.updateAutoCheck, isFalse);
      expect(harness.state.prefs.customMirror, 'https://mirror.example');
      harness.settings.updateSkippedTag = 'v0.5.0';
      expect(harness.settings.updateSkippedTag, 'v0.5.0');
      harness.settings.updateSkippedTag = null;
      expect(harness.settings.updateSkippedTag, isNull);
      harness.settings.updateSkippedTag = '';
      expect(harness.settings.updateSkippedTag, isNull);
      harness.controller.skipCurrent();
      expect(harness.state.phase, UpdatePhase.idle);
      harness.controller.consumeStartupOutcome();
      expect(harness.state.check.startupOutcome, UpdateStartupOutcome.none);

      final failing = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: FakeUpdateTransport(),
      );
      await failing.controller.start();
      await failing.controller.check(manual: true);
      expect(failing.state.phase, UpdatePhase.checkFailed);
      expect(failing.state.check.lastFailure, UpdateFailure.offline);
      await failing.controller.check();
      expect(failing.state.check.lastFailure, UpdateFailure.offline);

      final invalidInstalled = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: const InstalledRelease(
          version: null,
          buildNumber: null,
        ),
        transport: FakeUpdateTransport(),
      );
      registerCheck(invalidInstalled.transport, release);
      await invalidInstalled.controller.start();
      await invalidInstalled.controller.check(manual: true);
      expect(
        invalidInstalled.state.offer.selectionStatus,
        UpdateSelectionStatus.unsupported,
      );
      expect(invalidInstalled.state.check.lastFailure, isNull);
    },
  );

  test(
    'concurrent checks share one request and manual bypasses throttle',
    () async {
      final release = await buildSignedUpdate();
      final harness = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, release);
      await harness.controller.start();
      await Future.wait([
        harness.controller.check(manual: true),
        harness.controller.check(manual: true),
      ]);
      final manifestFetches = harness.transport.countWhere(
        (uri) => uri == updateManifestUri('v0.5.0'),
      );
      expect(manifestFetches, 1);
      expect(harness.state.phase, UpdatePhase.available);
      final before = harness.transport.requests.length;
      await harness.controller.check();
      expect(harness.transport.requests.length, before);
      harness.now[0] += const Duration(hours: 24).inMilliseconds;
      await harness.controller.check();
      expect(harness.transport.requests.length, greaterThan(before));
      expect(await harness.controller.openReleasePage(), isTrue);
      expect(
        harness.actions.openedReleases.last.toString(),
        contains('/releases/tag/v0.5.0'),
      );
    },
  );

  test(
    'a package corrupted after transfer is discarded and can be retried',
    () async {
      final release = await buildSignedUpdate();
      final asset = release.manifest.assetFor(windowsInstallerKey)!;
      final store = _CorruptFinalStore(asset.name);
      final harness = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        files: store,
      );
      registerCheck(harness.transport, release);
      final target = DownloadTarget(
        target: ReleaseTarget(
          tag: release.manifest.tag,
          version: release.manifest.version,
          buildNumber: release.manifest.buildNumber,
        ),
        asset: asset,
        manifestSha256: release.candidate.manifestSha256,
      );
      final relative = updateCachePath(target);

      await harness.controller.start();
      await harness.controller.check(manual: true);
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.downloadFailed);
      expect(harness.state.transfer.failure, UpdateFailure.integrity);
      expect(harness.files.files.containsKey(relative), isFalse);
      expect(harness.state.offer.candidate, isNotNull);

      store.spoil = false;
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.ready);
      expect(harness.state.phase, UpdatePhase.ready);
      expect(harness.files.files[relative], release.assetBytes[asset.name]);
    },
  );

  test(
    'portable builds reveal the archive and a persisted skip hides the offer',
    () async {
      final release = await buildSignedUpdate();
      const portable = InstallProfile(
        host: HostFacts(
          platform: UpdatePlatform.windows,
          arch: UpdateArch.x64,
          executablePath: r'C:\Users\me\Downloads\SSB_Runner\ssb_runner.exe',
        ),
        signals: InstallSignals(),
      );
      final harness = await createHarness(
        profile: portable,
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, release);
      await harness.controller.start();
      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.available);
      harness.controller.startDownload();
      await waitForPhase(harness, UpdatePhase.ready);
      expect(harness.state.offer.ready!.action, UpdateInstallAction.revealZip);
      expect(await harness.controller.reveal(), isTrue);
      expect(harness.actions.revealed.single, contains('.zip'));

      final skipped = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      skipped.settings.updateSkippedTag = release.manifest.tag;
      registerCheck(skipped.transport, release);
      await skipped.controller.start();
      await skipped.controller.check(manual: true);
      expect(skipped.state.phase, UpdatePhase.skipped);
      expect(
        skipped.state.offer.selectionStatus,
        UpdateSelectionStatus.skipped,
      );
      expect(skipped.state.offer.candidate!.manifest.tag, release.manifest.tag);
    },
  );

  test(
    'startup drops unknown pending installs and downloads missing on disk',
    () async {
      final release = await buildSignedUpdate();
      final installed = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(installed.transport, release);
      await installed.controller.start();
      await installed.controller.check(manual: true);
      installed.controller.startDownload();
      await waitForPhase(installed, UpdatePhase.ready);
      expect(await installed.controller.install(), isTrue);

      final unknown = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: InstalledRelease(
          version: parseCoreVersion('9.9.9'),
          buildNumber: 999999,
        ),
        transport: FakeUpdateTransport(),
        files: installed.files,
        settings: installed.settings,
      );
      await unknown.controller.start();
      expect(unknown.state.check.startupOutcome, UpdateStartupOutcome.none);
      final unknownState = UpdateRuntimeState.decode(
        await unknown.files.readText(UpdateStateStore.statePath),
      );
      expect(unknownState.pendingInstall, isNull);

      final ready = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(ready.transport, release);
      await ready.controller.start();
      await ready.controller.check(manual: true);
      ready.controller.startDownload();
      await waitForPhase(ready, UpdatePhase.ready);
      final asset = release.manifest.assetFor(windowsInstallerKey)!;
      final relative = updateCachePath(
        DownloadTarget(
          target: ReleaseTarget(
            tag: release.manifest.tag,
            version: release.manifest.version,
            buildNumber: release.manifest.buildNumber,
          ),
          asset: asset,
          manifestSha256: release.candidate.manifestSha256,
        ),
      );
      expect(ready.files.files.containsKey(relative), isTrue);
      await ready.files.delete(relative);

      final stale = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: FakeUpdateTransport(),
        files: ready.files,
        settings: ready.settings,
      );
      await stale.controller.start();
      expect(stale.state.phase, UpdatePhase.available);
      expect(stale.state.offer.candidate, isNotNull);
      final staleState = UpdateRuntimeState.decode(
        await stale.files.readText(UpdateStateStore.statePath),
      );
      expect(staleState.downloaded, isNull);
    },
  );

  test(
    'checks before platform services resolve never reach the network',
    () async {
      final harness = await createHarness(noPlatformServices: true);
      await harness.controller.check(manual: true);
      expect(harness.state.phase, UpdatePhase.idle);
      expect(harness.transport.requests, isEmpty);
      expect(harness.state.check.lastCheckAt, 0);
    },
  );

  test('install re-verifies the package after the session barrier', () async {
    final release = await buildSignedUpdate();
    final asset = release.manifest.assetFor(windowsInstallerKey)!;
    final files = MemoryFileStore();
    final relative = updateCachePath(
      DownloadTarget(
        target: ReleaseTarget(
          tag: release.manifest.tag,
          version: release.manifest.version,
          buildNumber: release.manifest.buildNumber,
        ),
        asset: asset,
        manifestSha256: release.candidate.manifestSha256,
      ),
    );
    final harness = await createHarness(
      profile: windowsProfile(),
      update: release,
      installedRelease: defaultInstalled,
      files: files,
      barrierOverride: () async {
        files.files[relative] = const [9, 9, 9];
        return true;
      },
    );
    registerCheck(harness.transport, release);
    await harness.controller.start();
    await harness.controller.check(manual: true);
    harness.controller.startDownload();
    await waitForPhase(harness, UpdatePhase.ready);
    expect(await harness.controller.install(), isFalse);
    expect(harness.state.phase, UpdatePhase.checkFailed);
    expect(harness.actions.commands, isEmpty);
    expect(harness.actions.exitCalls, 0);
  });

  test(
    'a cancelled download status clears the job and keeps the offer',
    () async {
      final release = await buildSignedUpdate();
      final harness = await createHarness(
        profile: macProfile(),
        update: release,
        installedRelease: defaultInstalled,
      );
      registerCheck(harness.transport, release);
      await harness.controller.start();
      await harness.controller.check(manual: true);
      final asset = release.manifest.assetFor(macosDmgKey)!;
      harness.transport.reply(
        updateReleaseAssetUri(release.manifest.tag, asset.name),
        failure: UpdateFailure.cancelled,
      );
      harness.controller.startDownload();
      expect(harness.state.phase, UpdatePhase.downloading);
      await waitForPhase(harness, UpdatePhase.available);
      expect(harness.state.phase, UpdatePhase.available);
      expect(
        harness.state.offer.selectionStatus,
        UpdateSelectionStatus.available,
      );
      expect(harness.state.offer.candidate!.manifest.tag, 'v0.5.0');
    },
  );

  test(
    'a host form becoming unsupported before finalize drops the download',
    () async {
      final release = await buildSignedUpdate();
      final transport = FakeUpdateTransport();
      final files = MemoryFileStore();
      final actions = FakeHostActions();
      final holder = _ProfileHolder(windowsProfile());
      final services = _MutableProfileServices(
        transport: transport,
        files: files,
        profile: holder.value,
        actions: actions,
        holder: holder,
      );
      final harness = await createHarness(
        profile: windowsProfile(),
        update: release,
        installedRelease: defaultInstalled,
        transport: transport,
        files: files,
        actions: actions,
        services: services,
      );
      registerCheck(harness.transport, release);
      await harness.controller.start();
      await harness.controller.check(manual: true);
      final asset = release.manifest.assetFor(windowsInstallerKey)!;
      final assetUri = updateReleaseAssetUri(release.manifest.tag, asset.name);
      final stream = StreamController<List<int>>();
      harness.transport.reply(assetUri, stream: stream.stream);
      harness.controller.startDownload();
      await Future<void>.delayed(Duration.zero);
      holder.value = const InstallProfile(
        host: HostFacts(
          platform: UpdatePlatform.linux,
          arch: UpdateArch.universal,
          executablePath: '/opt/ssb_runner/ssb_runner',
        ),
        signals: InstallSignals(),
      );
      stream.add(release.assetBytes[asset.name]!);
      await stream.close();
      await waitForPhase(harness, UpdatePhase.upToDate);
      expect(harness.state.phase, UpdatePhase.upToDate);
      expect(
        harness.state.offer.selectionStatus,
        UpdateSelectionStatus.unsupported,
      );
    },
  );

  test('auto check timer runs a throttled check when due', () async {
    final release = await buildSignedUpdate();
    final files = MemoryFileStore();
    const runtime = UpdateRuntimeState(
      channels: {
        'stable': ChannelCheckpoint(
          schedule: ChannelSchedule(failures: 1, lastFailureAt: 1),
        ),
      },
    );
    files.files[UpdateStateStore.statePath] = utf8.encode(runtime.encode());
    const nowMs = 1000000000000;
    final harness = await createHarness(
      profile: windowsProfile(),
      update: release,
      installedRelease: defaultInstalled,
      files: files,
      nowMs: nowMs,
    );
    registerCheck(harness.transport, release);
    await harness.controller.start();
    await Future<void>.delayed(Duration.zero);
    await waitForPhase(harness, UpdatePhase.available);
    expect(harness.state.check.lastCheckAt, nowMs);
    expect(harness.state.phase, UpdatePhase.available);
  });

  test('dependency providers expose production defaults', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppInfo.version = '0.4.0';
    AppInfo.buildNumber = '400003';
    addTearDown(() => AppInfo.apply(null));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    final database = AppDatabase(
      LazyDatabase(() async => throw StateError('unopened')),
    );
    final barrierManager = _BarrierManager(
      contestDataManager: ContestDataManager(
        audio: ContestAudioPorts(
          audioLoader: AudioLoader(),
          audioPlayer: AudioPlayer(),
          appSettings: settings,
        ),
        storage: ContestStoragePorts(
          appDatabase: database,
          callsignLoader: CallsignLoader(),
          dxccManager: DxccManager(database: database),
        ),
        inputHandler: ContestInputHandler(),
      ),
    );
    final container = createTestContainer(
      overrides: [contestManagerProvider.overrideWithValue(barrierManager)],
    );

    expect(container.read(updateTrustedKeysProvider), trustedUpdateKeys);
    final clock = container.read(updateClockProvider);
    expect(clock(), isA<DateTime>());
    final installed = container.read(updateInstalledProvider);
    expect(installed.version, isNotNull);
    expect(installed.version!.core, '0.4.0');
    expect(installed.buildNumber, 400003);
    final barrier = container.read(updateSessionBarrierProvider);
    expect(await barrier(), isTrue);
    expect(barrierManager.barrierCalls, 1);
    final services = await container.read(
      updatePlatformServicesProvider.future,
    );
    expect(services, isNotNull);
  });
}
