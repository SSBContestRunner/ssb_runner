import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/voice_warm_up_chip.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the chip stays hidden until the voice pack is warming up', (
    tester,
  ) async {
    final loader = AudioLoader();
    await _pump(tester, loader);

    expect(find.text('Loading voice pack…'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    loader.warmingUp.value = true;
    await tester.pump();

    expect(find.text('Loading voice pack…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    loader.warmingUp.value = false;
    await tester.pump();

    expect(find.text('Loading voice pack…'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the chip ignores pointers and sits under the topbar', (
    tester,
  ) async {
    final loader = AudioLoader()..warmingUp.value = true;
    await _pump(tester, loader);

    final positioned = tester.widget<Positioned>(
      find.ancestor(
        of: find.text('Loading voice pack…'),
        matching: find.byType(Positioned),
      ),
    );
    expect(positioned.top, 72);
    expect(positioned.right, 20);
    final ignore = tester
        .widgetList<IgnorePointer>(
          find.ancestor(
            of: find.text('Loading voice pack…'),
            matching: find.byType(IgnorePointer),
          ),
        )
        .first;
    expect(
      ignore.ignoring,
      isTrue,
      reason: 'feedback must never block a click on the console',
    );
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pump(WidgetTester tester, AudioLoader loader) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RepositoryProvider<AudioLoader>.value(
        value: loader,
        child: const Scaffold(body: Stack(children: [VoiceWarmUpChip()])),
      ),
    ),
  );
  await tester.pump();
}
