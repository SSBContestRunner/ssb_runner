import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart' show PhonicType;
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/l10n/locale_resolution.dart';
import 'package:ssb_runner/settings/settings_issue.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  test('phonic types resolve to their localized labels', () {
    expect(l10n.phonicTypeLabel(PhonicType.standard), l10n.phonicStandard);
    expect(l10n.phonicTypeLabel(PhonicType.location), l10n.phonicLocation);
    expect(l10n.phonicTypeLabel(PhonicType.mixed), l10n.phonicMixed);
  });

  test('every incoming accent resolves to its localized label', () {
    for (final accent in IncomingAccent.values) {
      expect(l10n.incomingAccentLabel(accent), isNotEmpty, reason: accent.id);
    }
    expect(l10n.incomingAccentLabel(IncomingAccent.auto), l10n.accentAuto);
    expect(l10n.incomingAccentLabel(IncomingAccent.china), l10n.accentChina);
  });

  test(
    'every contest exchange has its own label and unknown ids fall back',
    () {
      expect(
        l10n.contestExchangeLabel('IARU-HF', 'fb'),
        l10n.contestExchangeIaruHf,
      );
      expect(
        l10n.contestExchangeLabel('JIDX-SSB', 'fb'),
        l10n.contestExchangeJidx,
      );
      expect(
        l10n.contestExchangeLabel('CQ-WPX', 'fb'),
        l10n.contestExchangeCqWpx,
      );
      expect(l10n.contestExchangeLabel('nope', 'fb'), 'fb');
    },
  );

  test('every contest rules summary exists and unknown ids fall back', () {
    expect(l10n.contestRulesSummary('IARU-HF', 'fb'), l10n.contestRulesIaruHf);
    expect(l10n.contestRulesSummary('JIDX-SSB', 'fb'), l10n.contestRulesJidx);
    expect(l10n.contestRulesSummary('nope', 'fb'), 'fb');
  });

  group('settings issues', () {
    SettingsIssue issue(
      SettingsIssueKind kind, {
      String fieldId = 'power',
      int? min,
      int? max,
    }) => SettingsIssue(
      kind: kind,
      target: (
        tab: SettingsTab.contestStation,
        sectionId: null,
        fieldId: fieldId,
        fieldLabel: 'Power',
        focusKey: SettingsFocusKeys.exchangeField(fieldId),
      ),
      value: (min: min, max: max, current: null),
    );

    test('an invalid field reuses the localized "invalid" copy', () {
      expect(
        l10n.settingsIssueMessage(
          issue(SettingsIssueKind.exchangeInvalid, fieldId: 'cqZone'),
        ),
        l10n.fieldInvalid(l10n.fieldCqZone),
      );
    });

    test('an out-of-range field without bounds reports zero to zero', () {
      expect(
        l10n.settingsIssueMessage(issue(SettingsIssueKind.exchangeOutOfRange)),
        l10n.fieldRange(l10n.fieldPower, 0, 0),
      );
    });

    test('an out-of-range field with bounds reports the real range', () {
      expect(
        l10n.settingsIssueMessage(
          issue(SettingsIssueKind.exchangeOutOfRange, min: 1, max: 1500),
        ),
        l10n.fieldRange(l10n.fieldPower, 1, 1500),
      );
    });

    test('the issue path names the tab and the section', () {
      expect(
        l10n.settingsIssuePath(issue(SettingsIssueKind.exchangeMissing)),
        l10n.settingsPath(l10n.settingsTabContestStation),
      );
    });
  });

  group('locale resolution', () {
    const english = Locale('en');
    const japanese = Locale('ja');

    test('an empty supported list falls back to English', () {
      expect(resolveAppLocale(const [english], const []), english);
    });

    test('Japanese without a Japanese translation falls back to English', () {
      expect(resolveAppLocale(const [japanese], const [english]), english);
    });

    test(
      'Chinese without a scripted variant reuses a plain Chinese locale',
      () {
        expect(
          resolveAppLocale(
            const [Locale('zh', 'TW')],
            const [english, Locale('zh')],
          ),
          const Locale('zh'),
        );
      },
    );

    test(
      'Chinese with no Chinese translation at all falls back to English',
      () {
        expect(
          resolveAppLocale(const [Locale('zh', 'CN')], const [english]),
          english,
        );
      },
    );

    test(
      'an unsupported language falls back to the first supported locale',
      () {
        expect(
          resolveAppLocale(const [Locale('en', 'GB')], const [japanese]),
          japanese,
        );
        expect(
          resolveAppLocale(const [Locale('fr')], const [japanese]),
          japanese,
        );
      },
    );
  });

  group('AppL10n', () {
    tearDown(() {
      AppL10n.current = lookupAppLocalizations(const Locale('en'));
    });

    test('the holder reads English until a locale is installed', () {
      final fallback = AppL10n.current;

      expect(fallback.localeName, 'en');
      expect(AppL10n.current, same(fallback));
    });

    test('the installed localizations are handed out verbatim', () {
      final japanese = lookupAppLocalizations(const Locale('ja'));

      AppL10n.current = japanese;

      expect(AppL10n.current, same(japanese));
      expect(AppL10n.current.modeRun, isNotEmpty);
    });
  });
}
