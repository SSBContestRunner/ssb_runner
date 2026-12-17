import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app/app_boot_providers.dart';
import 'package:ssb_runner/state/contest/contest_core_providers.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/ui/main_page/app_topbar.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_update_section.dart';
import 'package:ssb_runner/ui/main_page/update_topbar.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/update_fakes.dart';

Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 200,
}) async {
  for (var i = 0; i < maxPumps; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('widget not found after pumping: $finder');
}

Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 200,
}) async {
  for (var i = 0; i < maxPumps; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isEmpty) {
      return;
    }
  }
  fail('widget still present after pumping: $finder');
}

Future<void> pumpFrames(WidgetTester tester, [int count = 3]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakePhaseNotifier extends SessionPhaseNotifier {
  new(this.phase);

  final ContestSessionPhase phase;

  @override
  ContestSessionPhase build() => phase;
}

class _StubUpdateController extends UpdateController {
  new();

  final List<bool> manualChecks = [];
  int consumeCalls = 0;

  @override
  UpdateUiState build() => const UpdateUiState();

  @override
  Future<void> start() async {}

  @override
  Future<void> check({bool manual = false}) async {
    manualChecks.add(manual);
  }

  @override
  void consumeStartupOutcome() {
    consumeCalls++;
    final current = state;
    state = UpdateUiState(
      transfer: current.transfer,
      offer: current.offer,
      prefs: current.prefs,
      check: UpdateCheckInfo(
        lastCheckAt: current.check.lastCheckAt,
        lastFailure: current.check.lastFailure,
        checking: current.check.checking,
      ),
    );
  }
}

class UiHarness {
  new({
    required this.settings,
    required this.transport,
    required this.files,
    required this.actions,
    required this.update,
    required this.now,
    required this.profile,
  });

  final AppSettings settings;
  final FakeUpdateTransport transport;
  final MemoryFileStore files;
  final FakeHostActions actions;
  final SignedUpdate update;
  final List<int> now;
  final InstallProfile profile;
}

InstallProfile _macProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.macos,
    arch: UpdateArch.arm64,
    executablePath: '/Applications/SSB Runner.app/Contents/MacOS/ssb_runner',
  ),
  signals: InstallSignals(),
);

InstallProfile _linuxDebProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.linux,
    arch: UpdateArch.x64,
    executablePath: '/opt/ssb_runner/ssb_runner',
  ),
  signals: InstallSignals(dpkgOwner: 'ssb-runner'),
);

InstallProfile _windowsPortableProfile() => const InstallProfile(
  host: HostFacts(
    platform: UpdatePlatform.windows,
    arch: UpdateArch.x64,
    executablePath: r'C:\Users\me\Downloads\SSB_Runner\ssb_runner.exe',
  ),
  signals: InstallSignals(),
);

InstallProfile _windowsProfile() => const InstallProfile(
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

const defaultSettings = <String, Object>{
  'setting_station_callsign': 'N1MM',
  'setting_training_duration_minutes': 30,
};

Future<({UiHarness harness, Widget widget})> buildUpdateUi(
  WidgetTester tester, {
  required Widget Function(UiHarness) builder,
  InstallProfile Function() profile = _macProfile,
  SignedUpdate? update,
  FakeUpdateTransport? transport,
  MemoryFileStore? files,
  FakeHostActions? actions,
  Map<String, Object> prefsData = defaultSettings,
  ContestSessionPhase phase = ContestSessionPhase.idle,
  Locale locale = const Locale('en'),
  double textScale = 1,
  Size size = const Size(1108, 772),
  UpdateController? customController,
  bool barrierResult = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.withData(prefsData);
  final settings = AppSettings(
    prefs: await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    ),
  );
  final resolvedTransport = transport ?? FakeUpdateTransport();
  final resolvedFiles = files ?? MemoryFileStore();
  final resolvedActions = actions ?? FakeHostActions();
  final release = update ?? await buildSignedUpdate();
  final now = [1000000];
  final resolvedProfile = profile();
  final services = UpdatePlatformServices(
    transport: resolvedTransport,
    files: resolvedFiles,
    profile: resolvedProfile,
    actions: resolvedActions,
  );
  final harness = UiHarness(
    settings: settings,
    transport: resolvedTransport,
    files: resolvedFiles,
    actions: resolvedActions,
    update: release,
    now: now,
    profile: resolvedProfile,
  );
  final widget = ProviderScope(
    retry: (_, _) => null,
    overrides: [
      appSettingsProvider.overrideWithValue(settings),
      updatePlatformServicesProvider.overrideWith((ref) async => services),
      updateInstalledProvider.overrideWithValue(
        InstalledRelease(
          version: parseCoreVersion('0.4.0'),
          buildNumber: 400003,
        ),
      ),
      updateTrustedKeysProvider.overrideWithValue([release.trustedKey]),
      updateClockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(now.first, isUtc: true),
      ),
      updateSessionBarrierProvider.overrideWithValue(() async => barrierResult),
      sessionPhaseProvider.overrideWith(() => _FakePhaseNotifier(phase)),
      audioOutputMonitorProvider.overrideWithValue(null),
      if (customController != null)
        updateControllerProvider.overrideWith(() => customController),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.light,
      builder: (context, child) {
        AppL10n.current = AppLocalizations.of(context);
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: builder(harness),
    ),
  );
  return (harness: harness, widget: widget);
}

UpdateController controllerOf(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(Scaffold)),
  listen: false,
).read(updateControllerProvider.notifier);

void registerCheck(FakeUpdateTransport transport, SignedUpdate update) {
  transport
    ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
    ..reply(
      updateLatestReleaseApiUri(),
      body: utf8.encode('{"tag_name":"${update.manifest.tag}"}'),
    );
  registerRelease(transport, update);
}

Future<void> pumpTopbarStates(
  WidgetTester tester,
  UiHarness harness, {
  required Locale locale,
  required double textScale,
}) async {
  await tester.pumpWidget(
    (await buildUpdateUi(
      tester,
      update: harness.update,
      transport: harness.transport,
      files: harness.files,
      actions: harness.actions,
      locale: locale,
      textScale: textScale,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    )).widget,
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('topbar shows each update state and drives the flow', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      profile: _windowsProfile,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    final release = harness.update;
    registerCheck(harness.transport, release);
    await tester.pumpWidget(built.widget);
    await tester.pump();

    final controller = controllerOf(tester);
    expect(find.byType(UpdateTopbarSlot), findsOneWidget);
    expect(tester.getSize(find.byType(UpdateTopbarSlot)).width, 160);
    expect(find.byKey(const Key('updateActionButton')), findsNothing);
    expect(tester.takeException(), isNull);

    await controller.start();
    await controller.check(manual: true);
    await tester.pump();
    expect(find.byKey(const Key('updateActionButton')), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);

    final asset = release.manifest.assetFor(windowsInstallerKey)!;
    final assetUri = updateReleaseAssetUri(release.manifest.tag, asset.name);
    final stream = StreamController<List<int>>();
    harness.transport.reply(assetUri, stream: stream.stream);
    await tester.tap(find.byKey(const Key('updateActionButton')));
    await tester.pump();
    expect(find.byKey(const Key('updateCancelButton')), findsOneWidget);
    expect(find.byKey(const Key('updateProgressText')), findsOneWidget);
    expect(find.text('Downloading 0%'), findsOneWidget);

    final body = release.assetBytes[asset.name]!;
    final half = body.length ~/ 2;
    stream.add(body.sublist(0, half));
    await tester.pump();
    final percent = (half * 100 / body.length).round();
    expect(find.text('Downloading $percent%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('updateCancelButton')));
    await tester.pump();
    expect(find.byKey(const Key('updateActionButton')), findsOneWidget);
    unawaited(stream.close());
    await tester.pump();

    final retryStream = StreamController<List<int>>();
    harness.transport.reply(assetUri, stream: retryStream.stream);
    await tester.tap(find.byKey(const Key('updateActionButton')));
    await tester.pump();
    retryStream.add(body);
    await tester.pump();
    expect(find.byKey(const Key('updateVerifyingText')), findsOneWidget);
    unawaited(retryStream.close());
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    expect(find.byKey(const Key('updateReadyButton')), findsOneWidget);
    expect(find.text('Install and restart'), findsOneWidget);

    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpFrames(tester);
    expect(find.text('Install SSB Runner v0.5.0?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('updateConfirmCancel')));
    await pumpUntilGone(tester, find.byKey(const Key('updateConfirmAction')));
    expect(find.byKey(const Key('updateReadyButton')), findsOneWidget);
    expect(harness.actions.exitCalls, 0);

    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.byKey(const Key('updateConfirmAction')));
    await tester.tap(find.byKey(const Key('updateConfirmAction')));
    await pumpFrames(tester, 10);
    expect(harness.actions.exitCalls, 1);
    expect(find.byKey(const Key('updateReadyButton')), findsNothing);
  });

  testWidgets('download failure shows retry and recovers', (tester) async {
    final built = await buildUpdateUi(
      tester,
      profile: _windowsProfile,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    await tester.pump();
    final asset = harness.update.manifest.assetFor(windowsInstallerKey)!;
    final assetUri = updateReleaseAssetUri(
      harness.update.manifest.tag,
      asset.name,
    );
    harness.transport.reply(assetUri, statusCode: 500);
    await tester.tap(find.byKey(const Key('updateActionButton')));
    await pumpUntilFound(tester, find.text('Download failed'));
    expect(find.text('Download failed'), findsOneWidget);
    expect(find.byKey(const Key('updateRetryButton')), findsOneWidget);
    harness.transport.reply(
      assetUri,
      body: harness.update.assetBytes[asset.name]!,
    );
    await tester.tap(find.byKey(const Key('updateRetryButton')));
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    expect(find.byKey(const Key('updateReadyButton')), findsOneWidget);
  });

  testWidgets('macOS ready action reveals the DMG without a dialog', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    controller.startDownload();
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    expect(find.text('Show DMG'), findsOneWidget);
    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.textContaining('DMG is selected'));
    expect(harness.actions.revealed, hasLength(1));
    expect(find.textContaining('DMG is selected'), findsOneWidget);
    expect(harness.actions.exitCalls, 0);
  });

  testWidgets('training confirmation warns and defaults to cancel', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      profile: _windowsProfile,
      phase: ContestSessionPhase.running,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    controller.startDownload();
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.text('End the current session?'));
    expect(find.text('End the current session?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('updateConfirmCancel')));
    await pumpUntilGone(tester, find.byKey(const Key('updateConfirmAction')));
    expect(find.byKey(const Key('updateReadyButton')), findsOneWidget);
    expect(harness.actions.exitCalls, 0);
  });

  for (final locale in const [
    Locale('en'),
    Locale('zh'),
    Locale('zh', 'Hant'),
    Locale('ja'),
  ]) {
    testWidgets('topbar layout stays fixed across update states ($locale)', (
      tester,
    ) async {
      final built = await buildUpdateUi(
        tester,
        locale: locale,
        textScale: 1.3,
        builder: (_) => const Scaffold(
          body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
        ),
      );
      final harness = built.harness;
      registerCheck(harness.transport, harness.update);
      await tester.pumpWidget(built.widget);
      await tester.pump();
      final brand = find.byKey(const Key('appBrandMark'));
      Rect brandRect() => tester.getRect(brand);
      final contest = find.text('CQ WPX');
      final trophy = find.byIcon(Icons.emoji_events_outlined);
      final brandBefore = brandRect();
      final contestBefore = tester.getRect(contest);
      final trophyBefore = tester.getRect(trophy);
      final controller = controllerOf(tester);

      await controller.start();
      await controller.check(manual: true);
      await tester.pump();
      expect(brandRect(), brandBefore);
      expect(tester.getRect(contest), contestBefore);
      expect(tester.getRect(trophy), trophyBefore);

      final asset = harness.update.manifest.assetFor(macosDmgKey)!;
      final assetUri = updateReleaseAssetUri(
        harness.update.manifest.tag,
        asset.name,
      );
      final stream = StreamController<List<int>>();
      harness.transport.reply(assetUri, stream: stream.stream);
      controller.startDownload();
      await tester.pump();
      expect(brandRect(), brandBefore);
      expect(tester.getRect(contest), contestBefore);
      expect(tester.getRect(trophy), trophyBefore);

      stream.add(harness.update.assetBytes[asset.name]!);
      await tester.pump();
      unawaited(stream.close());
      await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
      expect(brandRect(), brandBefore);
      expect(tester.getRect(contest), contestBefore);
      expect(tester.getRect(trophy), trophyBefore);
      expect(tester.getSize(find.byType(AppTopbar)).height, 64);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('settings section changes channel, auto check, skip and page', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      builder: (_) => const Scaffold(
        body: SingleChildScrollView(child: SettingsUpdateSection()),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    await tester.pump();

    expect(find.text('Update channel'), findsOneWidget);
    expect(find.text('Receives stable releases only.'), findsOneWidget);
    expect(find.textContaining('v0.5.0'), findsOneWidget);

    await tester.tap(find.text('Preview'));
    await pumpFrames(tester);
    expect(harness.settings.updateChannel, UpdateChannel.preview);
    expect(find.text('Receives stable and alpha releases.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('updateAutoCheckSwitch')));
    await pumpFrames(tester);
    expect(harness.settings.updateAutoCheck, isFalse);
    await tester.tap(find.byKey(const Key('updateSkipButton')));
    await pumpFrames(tester);
    expect(harness.settings.updateSkippedTag, 'v0.5.0');
    expect(find.byKey(const Key('updateSkipButton')), findsNothing);
    await tester.tap(find.byKey(const Key('updateReleasePageRow')));
    await pumpFrames(tester);
    expect(harness.actions.openedReleases, hasLength(1));
    expect(find.byKey(const Key('updateCheckNowRow')), findsOneWidget);
  });

  testWidgets('settings section renders in all supported locales', (
    tester,
  ) async {
    for (final locale in AppLocalizations.supportedLocales) {
      final built = await buildUpdateUi(
        tester,
        locale: locale,
        builder: (_) => const Scaffold(
          body: SingleChildScrollView(child: SettingsUpdateSection()),
        ),
      );
      await tester.pumpWidget(built.widget);
      await tester.pump();
      expect(find.byKey(const Key('updateChannelControl')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('settings section renders every check and failure status', (
    tester,
  ) async {
    final stub = _StubUpdateController();
    final built = await buildUpdateUi(
      tester,
      customController: stub,
      builder: (_) => const Scaffold(
        body: SingleChildScrollView(child: SettingsUpdateSection()),
      ),
    );
    await tester.pumpWidget(built.widget);
    await tester.pump();

    await tester.tap(find.byKey(const Key('updateCheckNowRow')));
    await tester.pump();
    expect(stub.manualChecks, [true]);

    stub.uiState = const UpdateUiState(check: UpdateCheckInfo(checking: true));
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);

    const verificationUnavailable =
        'Updates could not be verified. Open the release page to download '
        'manually.';
    const verificationFailures = {
      UpdateFailure.signature,
      UpdateFailure.integrity,
      UpdateFailure.conflict,
      UpdateFailure.format,
      UpdateFailure.unsupported,
    };
    for (final failure in UpdateFailure.values) {
      stub.uiState = UpdateUiState(
        check: UpdateCheckInfo(lastFailure: failure),
      );
      await tester.pump();
      expect(
        find.text(
          verificationFailures.contains(failure)
              ? verificationUnavailable
              : 'Could not check for updates.',
        ),
        findsOneWidget,
      );
    }

    for (final status in const [
      UpdateSelectionStatus.noSignedRelease,
      UpdateSelectionStatus.unsupported,
    ]) {
      stub.uiState = UpdateUiState(offer: UpdateOffer(selectionStatus: status));
      await tester.pump();
      expect(find.text(verificationUnavailable), findsOneWidget);
    }

    stub.uiState = const UpdateUiState(
      check: UpdateCheckInfo(lastCheckAt: 1000000),
    );
    await tester.pump();
    expect(
      find.text("You're on the latest version for this channel."),
      findsOneWidget,
    );
    expect(find.byKey(const Key('updateLastCheckedText')), findsOneWidget);

    stub.uiState = const UpdateUiState(
      transfer: UpdateTransferState(phase: UpdatePhase.upToDate),
    );
    await tester.pump();
    expect(
      find.text("You're on the latest version for this channel."),
      findsOneWidget,
    );

    stub.uiState = UpdateUiState(
      offer: UpdateOffer(
        candidate: built.harness.update.candidate,
        selectionStatus: UpdateSelectionStatus.available,
      ),
    );
    await tester.pump();
    expect(find.text('v0.5.0'), findsOneWidget);
  });

  testWidgets('portable builds reveal the ZIP and report failures', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      profile: _windowsPortableProfile,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    controller.startDownload();
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    expect(find.text('Show ZIP'), findsOneWidget);

    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.textContaining('The ZIP is selected'));
    expect(harness.actions.revealed, hasLength(1));
    expect(harness.actions.exitCalls, 0);

    await pumpUntilGone(tester, find.textContaining('The ZIP is selected'));
    harness.actions.revealResult = false;
    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.text('Could not start the installer.'));
  });

  testWidgets('installer confirmation shows the system installer copy', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      profile: _linuxDebProfile,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    controller.startDownload();
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));
    expect(find.text('Open installer'), findsOneWidget);

    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.text('Open the system installer?'));
    expect(
      find.text('Installation continues in the system installer.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Open installer'),
      ),
      findsOneWidget,
    );

    harness.actions.openInstallerResult = false;
    await tester.tap(find.byKey(const Key('updateConfirmAction')));
    await pumpUntilFound(tester, find.text('Could not start the installer.'));
    expect(harness.actions.exitCalls, 0);
  });

  testWidgets('training install failure reports the save error', (
    tester,
  ) async {
    final built = await buildUpdateUi(
      tester,
      profile: _windowsProfile,
      phase: ContestSessionPhase.running,
      barrierResult: false,
      builder: (_) => const Scaffold(
        body: Center(child: SizedBox(width: 1108, child: AppTopbar())),
      ),
    );
    final harness = built.harness;
    registerCheck(harness.transport, harness.update);
    await tester.pumpWidget(built.widget);
    final controller = controllerOf(tester);
    await controller.start();
    await controller.check(manual: true);
    controller.startDownload();
    await pumpUntilFound(tester, find.byKey(const Key('updateReadyButton')));

    await tester.tap(find.byKey(const Key('updateReadyButton')));
    await pumpUntilFound(tester, find.text('End the current session?'));
    await tester.tap(find.byKey(const Key('updateConfirmAction')));
    await pumpUntilFound(
      tester,
      find.text(
        'Training records could not be saved; the update was cancelled.',
      ),
    );
    expect(harness.actions.exitCalls, 0);
  });
}
