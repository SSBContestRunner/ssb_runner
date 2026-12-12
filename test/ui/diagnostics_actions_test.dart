import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/log_paths.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

void _mockFileSelector(Future<Object?> Function(MethodCall call) handler) {
  const channel = MethodChannel('plugins.flutter.io/file_selector');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void _mockClipboard(Future<Object?> Function(MethodCall call) handler) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) {
          if (call.method == 'Clipboard.setData') {
            return handler(call);
          }
          return Future<Object?>.value();
        });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

Future<BuildContext> _pumpActionHost(WidgetTester tester) async {
  late BuildContext captured;
  await tester.pumpWidget(
    ToastificationWrapper(
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return captured;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LogLocation? previousLocation;
  late List<String> previousHeader;

  setUp(() {
    previousLocation = LogSession.location;
    previousHeader = LogSession.headerLines;
  });

  tearDown(() {
    LogSession.location = previousLocation;
    LogSession.headerLines = previousHeader;
    toastification.dismissAll(delayForAnimation: false);
    toastification.managers.clear();
  });

  group('copyDiagnosticSummary', () {
    testWidgets('copies summary to clipboard and shows success toast', (
      tester,
    ) async {
      final logs = Directory.systemTemp.createTempSync('ssb_diag_copy');
      addTearDown(() => logs.deleteSync(recursive: true));
      File('${logs.path}/latest.log').writeAsStringSync('boot line\n');
      LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
      LogSession.headerLines = const <String>['os=test'];

      String? copiedText;
      _mockClipboard((call) async {
        final args = call.arguments as Map<Object?, Object?>;
        copiedText = args['text'] as String?;
        return null;
      });

      final context = await _pumpActionHost(tester);
      await tester.runAsync(() => copyDiagnosticSummary(context));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(copiedText, contains('SSB Runner diagnostic summary'));
      expect(copiedText, contains('boot line'));
      expect(find.text('Diagnostics copied'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets(
      'falls back to selectable dialog when clipboard throws and closes cleanly',
      (tester) async {
        final logs = Directory.systemTemp.createTempSync('ssb_diag_clip_err');
        addTearDown(() => logs.deleteSync(recursive: true));
        LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
        LogSession.headerLines = const <String>['os=fallback-check'];

        _mockClipboard((_) async {
          throw PlatformException(code: 'clipboard_denied');
        });

        final context = await _pumpActionHost(tester);
        final dialogFuture = copyDiagnosticSummary(context);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.text('Could not copy automatically. Select the text below.'),
          findsOneWidget,
        );
        expect(find.byType(SelectableText), findsOneWidget);
        final selectable = tester.widget<SelectableText>(
          find.byType(SelectableText),
        );
        expect(selectable.data, contains('os=fallback-check'));

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await dialogFuture;
      },
    );
  });

  group('exportDiagnosticArchive', () {
    testWidgets('does nothing when the user cancels save dialog', (
      tester,
    ) async {
      final logs = Directory.systemTemp.createTempSync('ssb_diag_cancel');
      addTearDown(() => logs.deleteSync(recursive: true));
      LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
      LogSession.headerLines = const <String>['os=test'];

      _mockFileSelector((_) async => null);

      final context = await _pumpActionHost(tester);
      await tester.runAsync(() => exportDiagnosticArchive(context));
      await tester.pump();

      expect(find.text('Log export failed'), findsNothing);
      expect(find.textContaining('Exported to'), findsNothing);
    });

    testWidgets(
      'writes zip archive, copies destination to clipboard, and shows toast',
      (tester) async {
        final logs = Directory.systemTemp.createTempSync('ssb_diag_export');
        final target = Directory.systemTemp.createTempSync('ssb_diag_out');
        addTearDown(() => logs.deleteSync(recursive: true));
        addTearDown(() => target.deleteSync(recursive: true));
        File('${logs.path}/latest.log').writeAsStringSync('export ok\n');
        LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
        LogSession.headerLines = const <String>['os=test'];

        final destination = '${target.path}/diag.zip';
        _mockFileSelector((call) async {
          return call.method == 'getSavePath' ? destination : null;
        });

        String? copiedPath;
        _mockClipboard((call) async {
          final args = call.arguments as Map<Object?, Object?>;
          copiedPath = args['text'] as String?;
          return null;
        });

        final context = await _pumpActionHost(tester);
        await tester.runAsync(() => exportDiagnosticArchive(context));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));

        expect(copiedPath, destination);
        expect(find.text('Exported to $destination'), findsOneWidget);
        final archive = ZipDecoder().decodeBytes(
          File(destination).readAsBytesSync(),
        );
        expect(
          archive.files.map((entry) => entry.name),
          containsAll(<String>['diagnostic-summary.txt', 'logs/latest.log']),
        );

        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('still confirms export when copying path to clipboard throws', (
      tester,
    ) async {
      final logs = Directory.systemTemp.createTempSync('ssb_diag_exp_noclip');
      final target = Directory.systemTemp.createTempSync('ssb_diag_out2');
      addTearDown(() => logs.deleteSync(recursive: true));
      addTearDown(() => target.deleteSync(recursive: true));
      LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
      LogSession.headerLines = const <String>['os=test'];

      final destination = '${target.path}/diag2.zip';
      _mockFileSelector((call) async {
        return call.method == 'getSavePath' ? destination : null;
      });
      _mockClipboard((_) async {
        throw PlatformException(code: 'clipboard_denied');
      });

      final context = await _pumpActionHost(tester);
      await tester.runAsync(() => exportDiagnosticArchive(context));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Exported to $destination'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('shows warning toast when exporting logs throws', (
      tester,
    ) async {
      final logs = Directory.systemTemp.createTempSync('ssb_diag_err');
      addTearDown(() => logs.deleteSync(recursive: true));
      LogSession.location = LogLocation(path: logs.path, fallbackIndex: 0);
      LogSession.headerLines = const <String>['os=test'];

      _mockFileSelector((_) async {
        throw PlatformException(code: 'save_failed', message: 'disk full');
      });

      final context = await _pumpActionHost(tester);
      await tester.runAsync(() => exportDiagnosticArchive(context));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Log export failed'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });
}
