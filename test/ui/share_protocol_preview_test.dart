import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: const <Locale>[Locale('en')],
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('new protocol preview is read-only and shows diagnostics', (
    tester,
  ) async {
    final result = ShareProtocolReader.readToken(
      'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ',
    );
    await tester.pumpWidget(
      _host(ShareProtocolReadonlyPreview(result: result)),
    );
    expect(
      find.byKey(const Key('shareProtocolReadonlyPreview')),
      findsOneWidget,
    );
    expect(find.text('Read-only share preview'), findsOneWidget);
    expect(find.textContaining('Summary: Supported'), findsOneWidget);
    expect(find.textContaining('Forwardable: Yes'), findsOneWidget);
    expect(find.text('Operations'), findsOneWidget);
    expect(find.text('View: Available'), findsOneWidget);
  });

  testWidgets('dialog copies the untouched original token', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const token =
        'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';
    final result = ShareProtocolReader.readToken(token);
    await tester.pumpWidget(_host(ShareProtocolPreviewDialog(result: result)));
    expect(find.text('Share preview'), findsOneWidget);
    await tester.tap(find.byKey(const Key('shareProtocolCopyOriginal')));
    await tester.pump();
    expect(copied, token);
    expect(find.text('Original link or token copied.'), findsOneWidget);
  });

  testWidgets('legacy results render a read-only historical notice', (
    tester,
  ) async {
    final result = ShareProtocolReader.readToken(
      'eyJlIjpbXX0',
      markerVersion: 'v2',
    );
    await tester.pumpWidget(
      _host(ShareProtocolReadonlyPreview(result: result)),
    );
    expect(find.byKey(const Key('shareProtocolReadonlyPreview')), findsOne);
  });
}
