import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';

void main() {
  testWidgets('new protocol preview is read-only and shows diagnostics', (
    tester,
  ) async {
    final result = ShareProtocolReader.readToken(
      'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ShareProtocolReadonlyPreview(result: result)),
      ),
    );
    expect(
      find.byKey(const Key('shareProtocolReadonlyPreview')),
      findsOneWidget,
    );
    expect(find.text('Read-only share preview'), findsOneWidget);
    expect(find.textContaining('Summary: supported'), findsOneWidget);
    expect(find.textContaining('Forwardable: yes'), findsOneWidget);
  });
}
