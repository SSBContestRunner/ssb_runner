import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview_rows.dart';

String _tokenForRawJson(String rawJson) {
  final compressed = ZLibEncoder(raw: true).convert(utf8.encode(rawJson));
  return base64Url.encode(compressed).replaceAll('=', '');
}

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
    final legacyToken = _tokenForRawJson('{"v":2,"gv":1,"pf":"practice"}');
    final result = ShareProtocolReader.readToken(
      legacyToken,
      markerVersion: 'v2',
    );
    expect(result.format, 'legacy');
    await tester.pumpWidget(
      _host(ShareProtocolReadonlyPreview(result: result)),
    );
    expect(find.byKey(const Key('shareProtocolReadonlyPreview')), findsOne);
    expect(find.byKey(const Key('sharePreviewLegacyNotice')), findsOne);
  });

  testWidgets('preview dialog close action dismisses dialog', (tester) async {
    const token =
        'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';
    final result = ShareProtocolReader.readToken(token);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: const <Locale>[Locale('en')],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('openPreviewDialog'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => ShareProtocolPreviewDialog(result: result),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('openPreviewDialog')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shareProtocolPreviewDialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shareProtocolClose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shareProtocolPreviewDialog')), findsNothing);
  });

  test('preview helper readers and inbox getter work', () {
    const token =
        'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';
    final webShare = readWebSharePreview(token);
    expect(webShare.format, 'new');
    expect(webShare.inputKind, 'url');
    final webChallenge = readWebChallengePreview(token);
    expect(webChallenge.format, 'new');
    final pasted = readPastedSharePreview(token);
    expect(pasted.format, 'new');
    final legacyToken = _tokenForRawJson('{"v":1,"gv":1,"pf":"practice"}');
    final forwardedLegacy = readForwardedSharePreview('  v1:$legacyToken  ');
    expect(forwardedLegacy.format, 'legacy');
    final forwarded = readForwardedSharePreview(' $token ');
    expect(forwarded.format, 'new');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(shareProtocolPreviewProvider.notifier);
    expect(notifier.preview, isNull);
    final preview = ShareProtocolResult()..format = 'new';
    notifier.preview = preview;
    expect(notifier.preview, same(preview));
    notifier.clear(ShareProtocolResult());
    expect(notifier.preview, same(preview));
    notifier.clear(preview);
    expect(notifier.preview, isNull);
  });

  test('preview rows render all status and metadata labels', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final result = ShareProtocolResult()
      ..summary = 'unsupported'
      ..validity = 'partially_invalid'
      ..support = 'partial'
      ..canForward = true
      ..operations = <String, String>{
        'view': 'retired',
        'forward': 'preview_only',
        'savePoster': 'unexpected',
        'd': 'legacy_missing',
        's': 'available',
      }
      ..display = <String, Object?>{
        'operatorCallsign': 'ABC',
        'mode': 'run',
        'difficultyId': 'custom',
        'effectCount': 2,
        'requiresCapability': 'chart',
        'unknownTopLevelType': 'chart',
      };
    final rows = SharePreviewRows.build(l10n, result);
    expect(
      rows.map((row) => row.$1),
      containsAll(<String>[
        l10n.sharePreviewOperator,
        l10n.sharePreviewMode,
        l10n.sharePreviewDifficulty,
        l10n.sharePreviewEffects,
        l10n.sharePreviewRequires,
        l10n.sharePreviewUnknownContent,
      ]),
    );
    final ops = SharePreviewRows.operations(l10n, result).toList();
    expect(ops.length, result.operations.length);
    final countResult = ShareProtocolResult()
      ..operations = <String, String>{'view': 'available'}
      ..display = <String, Object?>{'unknownTopLevelCount': 2};
    final countRows = SharePreviewRows.build(l10n, countResult);
    expect(countRows.any((row) => row.$2 == '2'), isTrue);
  });
}
