import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/navigation/external_link.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';

Widget _wrap(Widget child) {
  return ProviderScope(
    retry: (_, _) => null,
    overrides: [isContestRunningProvider.overrideWithValue(false)],
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  tearDown(() {
    AppInfo.apply(null);
    AppInfo.debugResetBuildInfo();
    debugOpenExternalUrl = openExternalUrl;
    debugNavigateToUrl = navigateToUrl;
  });

  group('AppInfo build metadata', () {
    test('parses valid commit SHA, channel, and HTTPS URLs', () {
      AppInfo.apply(
        PackageInfo(
          appName: 'SSB Runner',
          packageName: 'com.ssbrunner.app',
          version: '0.4.0',
          buildNumber: '400001',
        ),
      );
      AppInfo.debugOverrideBuildInfo(
        gitCommit: 'ABCDEF1234567890abcdef1234567890abcdef12',
        releaseChannel: 'nightly',
        channelSwitchUrl: 'https://app.ssbrunner.com',
        repoUrl: 'https://github.com/SSBContestRunner/ssb_runner/',
      );

      expect(AppInfo.channel, ReleaseChannel.nightly);
      expect(AppInfo.isNightly, isTrue);
      expect(AppInfo.gitCommitShort, 'abcdef1');
      expect(
        AppInfo.commitUri.toString(),
        'https://github.com/SSBContestRunner/ssb_runner/commit/abcdef1234567890abcdef1234567890abcdef12',
      );
      expect(AppInfo.channelSwitchUri.toString(), 'https://app.ssbrunner.com');
    });

    test('rejects invalid commit SHA and non-https channel URLs', () {
      AppInfo.debugOverrideBuildInfo(
        gitCommit: 'not-a-sha!',
        releaseChannel: 'unknown',
        channelSwitchUrl: 'javascript:alert(1)',
      );

      expect(AppInfo.channel, ReleaseChannel.local);
      expect(AppInfo.gitCommit, isNull);
      expect(AppInfo.commitUri, isNull);
      expect(AppInfo.channelSwitchUri, isNull);
    });
  });

  group('ReleaseChannelBadge & AppVersionLabel', () {
    testWidgets('renders plain version when no commit SHA is injected', (
      tester,
    ) async {
      AppInfo.apply(
        PackageInfo(
          appName: 'SSB Runner',
          packageName: 'com.ssbrunner.app',
          version: '0.3.0',
          buildNumber: '300009',
        ),
      );

      await tester.pumpWidget(
        _wrap(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [ReleaseChannelBadge(), AppVersionLabel()],
          ),
        ),
      );

      expect(find.text('v0.3.0·300009'), findsOneWidget);
      expect(find.byKey(const Key('appCommitLink')), findsNothing);
      expect(find.byKey(const Key('channelSwitchTrigger')), findsNothing);
    });

    testWidgets('links commit SHA to GitHub and switches channels', (
      tester,
    ) async {
      final opened = <Uri>[];
      final navigated = <Uri>[];
      debugOpenExternalUrl = (url) {
        opened.add(url);
        return true;
      };
      debugNavigateToUrl = (url) {
        navigated.add(url);
        return true;
      };

      AppInfo.apply(
        PackageInfo(
          appName: 'SSB Runner',
          packageName: 'com.ssbrunner.app',
          version: '0.4.0',
          buildNumber: '400001',
        ),
      );
      AppInfo.debugOverrideBuildInfo(
        gitCommit: '1234567890abcdef1234567890abcdef12345678',
        releaseChannel: 'nightly',
        channelSwitchUrl: 'https://app.ssbrunner.com',
      );

      await tester.pumpWidget(
        _wrap(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [ReleaseChannelBadge(), AppVersionLabel()],
          ),
        ),
      );

      expect(find.text('NIGHTLY'), findsOneWidget);
      expect(find.text('1234567'), findsOneWidget);

      await tester.tap(find.byKey(const Key('appCommitLink')));
      await tester.pump();
      expect(opened, <Uri>[
        Uri.parse(
          'https://github.com/SSBContestRunner/ssb_runner/commit/1234567890abcdef1234567890abcdef12345678',
        ),
      ]);

      await tester.tap(find.byKey(const Key('channelSwitchTrigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('channelMenuSwitchItem')));
      await tester.pumpAndSettle();

      expect(navigated, <Uri>[Uri.parse('https://app.ssbrunner.com')]);
    });
  });
}
