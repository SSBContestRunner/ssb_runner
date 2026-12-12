import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/navigation/external_link.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';

import 'qso_voice_replay_fakes.dart';

const _channelUrl = 'https://app.ssbrunner.com';
const _repoUrl = 'https://github.com/SSBContestRunner/ssb_runner/';
const _commit = '1234567890abcdef1234567890abcdef12345678';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    _applyBuild(releaseChannel: 'stable', gitCommit: _commit);
  });

  tearDown(() {
    AppInfo.apply(null);
    AppInfo.debugResetBuildInfo();
    debugOpenExternalUrl = openExternalUrl;
    debugNavigateToUrl = navigateToUrl;
  });

  test('openBuildCommitUrl forwards to the browser seam', () {
    final opened = <Uri>[];
    debugOpenExternalUrl = (url) {
      opened.add(url);
      return true;
    };

    openBuildCommitUrl(Uri.parse('https://example.test/commit'));

    expect(opened, <Uri>[Uri.parse('https://example.test/commit')]);
  });

  testWidgets('a stable build shows the stable pill and its switch entry', (
    tester,
  ) async {
    final navigated = <Uri>[];
    debugNavigateToUrl = (url) {
      navigated.add(url);
      return true;
    };

    await _pump(tester, running: false);

    expect(find.text('Stable'), findsOneWidget);
    expect(find.text('Nightly'), findsNothing);

    await tester.tap(find.byKey(const Key('channelSwitchTrigger')));
    await tester.pumpAndSettle();

    expect(find.text('Switch to Nightly'), findsWidgets);
    expect(find.byIcon(Icons.science_outlined), findsOneWidget);

    await tester.tap(find.byKey(const Key('channelMenuSwitchItem')));
    await tester.pumpAndSettle();

    expect(navigated, <Uri>[
      Uri.parse(_channelUrl),
    ], reason: 'standby switches without a confirmation');
    expect(find.text('Switch release channel?'), findsNothing);
  });

  testWidgets('switching during a run asks first and honours cancel', (
    tester,
  ) async {
    final navigated = <Uri>[];
    debugNavigateToUrl = (url) {
      navigated.add(url);
      return true;
    };

    await _pump(tester, running: true);

    await tester.tap(find.byKey(const Key('channelSwitchTrigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channelMenuSwitchItem')));
    await tester.pumpAndSettle();

    expect(find.text('Switch release channel?'), findsOneWidget);
    expect(
      find.text(
        'A practice session is currently running. Switching will leave this page.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(navigated, isEmpty);
    expect(find.text('Switch release channel?'), findsNothing);

    await tester.tap(find.byKey(const Key('channelSwitchTrigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channelMenuSwitchItem')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();

    expect(navigated, <Uri>[Uri.parse(_channelUrl)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the commit entry opens the exact GitHub commit', (tester) async {
    final opened = <Uri>[];
    debugOpenExternalUrl = (url) {
      opened.add(url);
      return true;
    };

    await _pump(tester, running: false);

    await tester.tap(find.byKey(const Key('channelSwitchTrigger')));
    await tester.pumpAndSettle();
    expect(find.text('View commit 1234567 on GitHub'), findsOneWidget);

    await tester.tap(find.byKey(const Key('channelMenuCommitItem')));
    await tester.pumpAndSettle();

    expect(opened, <Uri>[
      Uri.parse(
        'https://github.com/SSBContestRunner/ssb_runner/commit/'
        '1234567890abcdef1234567890abcdef12345678',
      ),
    ]);
    expect(tester.takeException(), isNull);
  });
}

void _applyBuild({required String releaseChannel, required String gitCommit}) {
  AppInfo.apply(
    PackageInfo(
      appName: 'SSB Runner',
      packageName: 'com.ssbrunner.app',
      version: '0.4.0',
      buildNumber: '400001',
    ),
  );
  AppInfo.debugOverrideBuildInfo(
    gitCommit: gitCommit,
    releaseChannel: releaseChannel,
    channelSwitchUrl: _channelUrl,
    repoUrl: _repoUrl,
  );
}

Future<void> _pump(WidgetTester tester, {required bool running}) async {
  final settings = await createTestSettings();
  final manager = ReplayTestManager(
    contestDataManager: buildTestDataManager(settings),
    initialRunning: running,
  );
  addTearDown(manager.dispose);

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RepositoryProvider<ContestManager>.value(
        value: manager,
        child: const Scaffold(body: Center(child: ReleaseChannelBadge())),
      ),
    ),
  );
  await tester.pump();
}
