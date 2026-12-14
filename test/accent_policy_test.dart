import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Every DXCC entity the accent table maps explicitly.
const Map<int, String> _mappedDxcc = {
  339: 'JP',
  177: 'JP',
  192: 'JP', // Japan
  54: 'RU',
  126: 'RU',
  15: 'RU', // Russian
  223: 'UK',
  279: 'UK',
  294: 'UK',
  265: 'UK',
  114: 'UK',
  122: 'UK',
  106: 'UK', // British English
  324: 'IN',
  11: 'IN',
  142: 'IN', // India
  387: 'IN',
  293: 'IN',
  299: 'IN',
  46: 'IN',
  381: 'IN',
  327: 'IN',
  375: 'IN',
  345: 'IN',
  511: 'IN',
  312: 'IN',
  143: 'IN',
  309: 'IN', // India / SEA
  318: 'CN',
  321: 'CN',
  152: 'CN',
  386: 'CN', // Chinese
};

/// Entities deliberately left out of the table; they must fall back to US.
const List<int> _fallbackDxcc = [
  1, // Canada
  150, // Australia
  170, // New Zealand
  288, // Ukraine
  27, // Belarus
  130, // Kazakhstan
  292, // Uzbekistan
  372, // Pakistan
  230, // Germany
  291, // United States
  -1,
  0,
  9999,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('the DXCC table maps every supported entity to its accent', () {
    for (final entry in _mappedDxcc.entries) {
      expect(
        AccentPolicy.accentForDxccId(entry.key),
        entry.value,
        reason: 'DXCC ${entry.key}',
      );
    }
  });

  test('entities outside the table fall back to US', () {
    for (final dxccId in _fallbackDxcc) {
      expect(
        AccentPolicy.accentForDxccId(dxccId),
        'US',
        reason: 'DXCC $dxccId',
      );
    }
  });

  test('a fixed accent overrides every incoming entity', () {
    for (final accent in IncomingAccent.values) {
      final assetDir = accent.assetDir;
      if (assetDir == null) {
        continue;
      }

      final policy = AccentPolicy(accent);
      for (final dxccId in [..._mappedDxcc.keys, ..._fallbackDxcc]) {
        expect(
          policy.resolve(isMe: false, dxccId: dxccId),
          assetDir,
          reason: '${accent.id} / DXCC $dxccId',
        );
      }
    }
  });

  test('own audio always uses the neutral Global voice', () {
    for (final accent in IncomingAccent.values) {
      expect(
        AccentPolicy(accent).resolve(isMe: true, dxccId: 339),
        myAudioAccentDir,
      );
    }
  });

  group('AccentResolver', () {
    test('automatic mode queries each distinct caller once per round', () {
      final lookup = _CountingLookup({
        'JA1AAA': 339,
        'G3AB': 223,
        'UA0A': 15,
        'VU25EE': 324,
        '4W/K7CO': 46,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);

      expect(resolver.resolveIncoming('JA1AAA'), 'JP');
      expect(resolver.resolveIncoming('G3AB'), 'UK');
      expect(resolver.resolveIncoming('UA0A'), 'RU');
      expect(resolver.resolveIncoming('VU25EE'), 'IN');
      expect(resolver.resolveIncoming('4W/K7CO'), 'IN');
      expect(lookup.calls, 5);

      // A re-send of the same callers is served from the round's memo.
      expect(resolver.resolveIncoming('JA1AAA'), 'JP');
      expect(lookup.calls, 5);
    });

    test('a fixed accent never queries the DXCC table', () {
      final lookup = _CountingLookup({'JA1AAA': 339, 'G3AB': 223});
      final resolver = _resolver(IncomingAccent.russia, lookup);

      expect(resolver.resolveAll(['JA1AAA', 'G3AB']), {
        'JA1AAA': 'RU',
        'G3AB': 'RU',
      });
      expect(lookup.calls, 0);
    });

    test('an empty caller or an empty list resolves without a lookup', () {
      final lookup = _CountingLookup({});
      final resolver = _resolver(IncomingAccent.auto, lookup);

      expect(resolver.resolveIncoming(''), 'US');
      expect(resolver.resolveIncoming('   '), 'US');
      expect(resolver.resolveAll(const []), isEmpty);
      expect(lookup.calls, 0);
    });

    test('unmapped or failed lookups fall back to US and stay cached', () {
      final lookup = _CountingLookup({
        'VE3AAA': 1,
        'DL100ANA': 230,
        'K1AC': 291,
        'ZZ1ZZ': -1,
        'ZZ2ZZ': 0,
        'ZZ3ZZ': 9999,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);

      for (final call in ['VE3AAA', 'DL100ANA', 'K1AC']) {
        expect(resolver.resolveIncoming(call), 'US', reason: call);
      }
      expect(lookup.calls, 3);

      // Sentinel misses from the prefix lookup are treated exactly like an
      // unknown entity.
      for (final call in ['ZZ1ZZ', 'ZZ2ZZ', 'ZZ3ZZ']) {
        expect(resolver.resolveIncoming(call), 'US', reason: call);
      }
      expect(lookup.calls, 6);

      // A second read of the same callers reuses the cached US fallback.
      for (final call in [
        'VE3AAA',
        'DL100ANA',
        'K1AC',
        'ZZ1ZZ',
        'ZZ2ZZ',
        'ZZ3ZZ',
      ]) {
        expect(resolver.resolveIncoming(call), 'US', reason: call);
      }
      expect(lookup.calls, 6);
    });

    test('Chinese entities share the Chinese accent once per round', () {
      final lookup = _CountingLookup({
        'BY0AB': 318,
        'VR2ABC': 321,
        'XX9ABC': 152,
        'BV0AB': 386,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);

      for (final call in ['BY0AB', 'VR2ABC', 'XX9ABC', 'BV0AB']) {
        expect(resolver.resolveIncoming(call), 'CN', reason: call);
      }
      expect(lookup.calls, 4);

      // The re-send is served from the round's memo.
      for (final call in ['BY0AB', 'VR2ABC', 'XX9ABC', 'BV0AB']) {
        expect(resolver.resolveIncoming(call), 'CN', reason: call);
      }
      expect(lookup.calls, 4);
    });

    test('the same entity keeps the same accent in a pile-up batch', () {
      final lookup = _CountingLookup({
        'AB4LD': 291,
        'K7ZZ': 291,
        'WW7XX': 291,
        'JA1AAA': 339,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);

      expect(resolver.resolveAll(['AB4LD', 'K7ZZ', 'WW7XX', 'JA1AAA']), {
        'AB4LD': 'US',
        'K7ZZ': 'US',
        'WW7XX': 'US',
        'JA1AAA': 'JP',
      });
      expect(lookup.calls, 4);
    });

    test('duplicate callers reuse one lookup and preserve order', () {
      final lookup = _CountingLookup({'JA1AAA': 339, 'JA1ADN': 339});
      final resolver = _resolver(IncomingAccent.auto, lookup);

      expect(resolver.resolveAll(['JA1AAA', 'JA1ADN', 'JA1AAA']), {
        'JA1AAA': 'JP',
        'JA1ADN': 'JP',
      });
      expect(lookup.calls, 2);
    });

    test('a changed order or a partial re-send never re-queries', () {
      final lookup = _CountingLookup({
        'AB4LD': 291,
        'G3AB': 223,
        'JA1AAA': 339,
        'UA0A': 15,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);
      final first = resolver.resolveAll(['AB4LD', 'G3AB', 'JA1AAA', 'UA0A']);
      expect(first, hasLength(4));
      expect(lookup.calls, 4);

      expect(resolver.resolveAll(['UA0A', 'JA1AAA', 'G3AB', 'AB4LD']), {
        'UA0A': 'RU',
        'JA1AAA': 'JP',
        'G3AB': 'UK',
        'AB4LD': 'US',
      });
      expect(resolver.resolveAll(['G3AB', 'AB4LD']), {
        'G3AB': 'UK',
        'AB4LD': 'US',
      });
      expect(lookup.calls, 4);
    });

    test('a missing member is resolved once and reused on later re-sends', () {
      final lookup = _CountingLookup({
        'AB4LD': 291,
        'G3AB': 223,
        'JA1AAA': 339,
        'UA0A': 15,
      });
      final resolver = _resolver(IncomingAccent.auto, lookup);

      // The round's map started with only three members resolved.
      expect(resolver.resolveAll(['AB4LD', 'G3AB', 'JA1AAA']), {
        'AB4LD': 'US',
        'G3AB': 'UK',
        'JA1AAA': 'JP',
      });
      expect(lookup.calls, 3);

      expect(resolver.resolveIncoming('UA0A'), 'RU');
      expect(lookup.calls, 4);

      const calls = <String>['AB4LD', 'G3AB', 'JA1AAA', 'UA0A'];
      calls.forEach(resolver.resolveIncoming);
      expect(lookup.calls, 4);
    });

    test('beginRound drops the previous round memo', () {
      final lookup = _CountingLookup({'JA1AAA': 339});
      final resolver = _resolver(IncomingAccent.auto, lookup);

      expect(resolver.resolveIncoming('JA1AAA'), 'JP');
      expect(resolver.peek('JA1AAA'), 'JP');
      expect(lookup.calls, 1);

      resolver.beginRound();
      expect(resolver.peek('JA1AAA'), isNull);
      expect(resolver.resolveIncoming('JA1AAA'), 'JP');
      expect(lookup.calls, 2);
    });
  });

  test('incoming accent persists and defaults to auto', () async {
    expect(IncomingAccent.fromId(null), IncomingAccent.auto);
    expect(IncomingAccent.fromId('unknown'), IncomingAccent.auto);

    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    expect(settings.incomingAccent, IncomingAccent.auto);

    settings.incomingAccent = IncomingAccent.uk;
    expect(AppSettings(prefs: prefs).incomingAccent, IncomingAccent.uk);
  });

  test('the Chinese accent is last so shared accent ids stay stable', () {
    // Share and challenge payloads encode an accent by its position in
    // `values`, so a new accent may only be appended.
    expect(IncomingAccent.values.last, IncomingAccent.china);
    expect(IncomingAccent.china.id, 'cn');
    expect(IncomingAccent.china.assetDir, 'CN');
    expect(IncomingAccent.fromId('cn'), IncomingAccent.china);
  });

  test('reviews record the accent and decode legacy entries as auto', () {
    final metadata = TrainingRunMetadata(
      session: TrainingSession(
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX SSB',
        modeId: TrainingMode.run.id,
        difficultyId: TrainingDifficulty.standard.id,
      ),
      environment: TrainingRunEnvironment(
        seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 2),
        accentId: IncomingAccent.us.id,
      ),
      start: TrainingRunStart(
        runId: 'run-1',
        startedAt: DateTime.utc(2026, 1, 1, 12),
      ),
    );
    final review = TrainingRunReview.fromQsos(
      metadata: metadata,
      qsos: const [],
      score: 0,
      timing: TrainingRunTiming(endedAt: DateTime.now().toUtc()),
    );

    expect(TrainingRunReview.decode(review.encode()).metadata.accentId, 'us');

    final legacy = Map<String, Object>.of(review.toJson())..remove('accentId');
    final decoded = TrainingRunReview.decode(jsonEncode(legacy));
    expect(decoded.metadata.accentId, 'auto');
  });
}

AccentResolver _resolver(IncomingAccent accent, _CountingLookup lookup) {
  return AccentResolver(
    policy: AccentPolicy(accent),
    lookupDxccId: lookup.resolve,
  );
}

class _CountingLookup {
  new(this._dxccByCall);

  final Map<String, int> _dxccByCall;
  int calls = 0;

  int resolve(String callsign) {
    calls++;
    return _dxccByCall[callsign] ?? -1;
  }
}
