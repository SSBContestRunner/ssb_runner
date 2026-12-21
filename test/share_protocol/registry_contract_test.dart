import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/share_protocol/registry.g.dart';

const String _fixedSampleAToken =
    'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';

Map<String, Object?> _readJson(String path) {
  final decoded = jsonDecode(File(path).readAsStringSync());
  return decoded! as Map<String, Object?>;
}

Object? _stripKeys(Object? value, Set<String> keys) {
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (!keys.contains(entry.key))
          '${entry.key}': _stripKeys(entry.value, keys),
    };
  }
  if (value is List) {
    return value.map((item) => _stripKeys(item, keys)).toList(growable: false);
  }
  return value;
}

String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

String _decodeTokenJson(String token) {
  final padding = '=' * ((4 - token.length % 4) % 4);
  final compressed = base64Url.decode('$token$padding');
  final raw = ZLibDecoder(raw: true).convert(compressed);
  return utf8.decode(raw);
}

void main() {
  group('generated share protocol registry', () {
    test('matches the checked-in contract registry projection', () {
      final registry = _readJson('protocol/share/registry.json');
      expect(shareProtocolRegistryVersion, 1);
      expect(
        shareProtocolRegistry['registryVersion'],
        registry['registryVersion'],
      );

      final expected = Map<String, Object?>.from(registry);
      expected['types'] = _stripKeys(expected['types'], <String>{'sampleIds'});
      expected['behaviorProfiles'] = _stripKeys(
        expected['behaviorProfiles'],
        <String>{'sourceDependencies'},
      );

      final expectedKeys = <String>[
        'protocol',
        'types',
        'fields',
        'operations',
        'capabilities',
        'resources',
        'behaviorProfiles',
        'legacy',
      ];
      final comparable = Map<String, Object?>.from(shareProtocolRegistry)
        ..remove('domain')
        ..remove('registryVersion');
      expect(comparable.keys.toSet(), expectedKeys.toSet());
      for (final key in expectedKeys) {
        expect(comparable[key], equals(expected[key]), reason: key);
      }
    });

    test('publishes domain tables frozen from Dart sources', () {
      final domain = shareProtocolRegistry['domain']! as Map<String, Object?>;
      expect(domain['contests'], <String>[
        'CQ-WPX',
        'CQ-WW-SSB',
        'ARRL-DX',
        'IARU-HF',
        'JIDX-SSB',
      ]);
      expect(domain['modes'], <String>['run', 'search-and-pounce', 'pileup']);
      expect(domain['phonics'], <String>['standard', 'location', 'mixed']);
      expect(domain['myAudioAccentDir'], 'Global');
      expect(domain['defaultAccentDir'], 'US');

      final accents = (domain['accents']! as List).cast<Map<String, Object?>>();
      expect(accents.map((entry) => entry['id']), <String>[
        'auto',
        'us',
        'uk',
        'jp',
        'ru',
        'in',
        'cn',
      ]);

      final difficulty = domain['difficulty']! as Map<String, Object?>;
      expect(difficulty['officialIds'], <String>[
        'beginner',
        'standard',
        'advanced',
      ]);
      expect(difficulty['customId'], 'custom');
      expect(difficulty['defaultId'], 'standard');
      expect(difficulty['baselineVersion'], 1);

      final presets = (difficulty['presets']! as List)
          .cast<Map<String, Object?>>();
      final byId = <String, Map<String, Object?>>{
        for (final preset in presets) '${preset['id']}': preset,
      };
      expect(byId.keys.toList(), <String>['beginner', 'standard', 'advanced']);
      expect(byId['beginner']!['speed'], 100);
      expect(byId['beginner']!['snr'], 20);
      expect(byId['standard']!['speed'], 108);
      expect(byId['standard']!['snr'], 10);
      expect(byId['standard']!['qsb'], 2);
      expect(byId['standard']!['rtty'], 0);
      expect(byId['advanced']!['speed'], 118);
      expect(byId['advanced']!['snr'], 3);
      expect(byId['advanced']!['stations'], 4);
      expect(byId['advanced']!['freq'], 2);
      expect(byId['advanced']!['version'], 1);
    });

    test('contains all registered types, fields, operations and resources', () {
      final types = (shareProtocolRegistry['types']! as List)
          .cast<Map<String, Object?>>();
      expect(types, hasLength(22));
      final topLevel =
          types
              .where((entry) => entry['parentPath'] == '/e')
              .map((entry) => entry['id'])
              .toList()
            ..sort();
      expect(topLevel, <String>['c', 'd', 'o', 'p', 'r', 's', 'v']);
      for (final type in types) {
        final handlers = type['handlers']! as Map<String, Object?>;
        expect('${handlers['dart']}', endsWith('Reader'));
        expect('${handlers['js']}', startsWith('shareProtocolRead'));
      }

      final resources = (shareProtocolRegistry['resources']! as List)
          .cast<Map<String, Object?>>();
      expect(resources, hasLength(115));
      final categories = <String, int>{};
      for (final resource in resources) {
        final category = '${resource['category']}';
        categories[category] = (categories[category] ?? 0) + 1;
      }
      expect(categories, <String, int>{'pool': 5, 'audio': 105, 'rules': 5});
      final operations = (shareProtocolRegistry['operations']! as List)
          .cast<Map<String, Object?>>()
          .map((entry) => entry['id'])
          .toSet();
      expect(
        operations,
        containsAll(<String>['view', 'forward', 'savePoster', 'd', 's', 'c']),
      );
      expect(shareProtocolRegistry['capabilities'], isEmpty);
    });

    test('release manifests match dependencies, digests and fixtures', () {
      final registryFile = File('protocol/share/registry.json');
      final registryBytes = registryFile.readAsBytesSync();
      final registry = _readJson('protocol/share/registry.json');
      final release = _readJson('protocol/share/releases/protocol-1.json');
      final dependencies = _readJson(
        'protocol/share/releases/protocol-1-dependencies.json',
      );

      expect(release['releaseSchema'], 1);
      expect(release['releaseId'], 'protocol-1');
      expect(release['registryDigest'], _sha256Hex(registryBytes));

      final releaseResources = (release['resources']! as List)
          .cast<Map<String, Object?>>();
      expect(releaseResources, hasLength(115));
      final dependencyResources =
          dependencies['resources']! as Map<String, Object?>;
      expect(dependencyResources.keys.length, releaseResources.length);
      for (final resource in releaseResources) {
        final id = '${resource['id']}';
        final lines = (dependencyResources[id]! as List).cast<String>();
        expect(resource['dependencyCount'], lines.length);
        expect(lines, isNotEmpty);
        final expectedDigest = _sha256Hex(
          utf8.encode(lines.map((line) => '$line\n').join()),
        );
        expect(resource['digest'], expectedDigest, reason: id);
        final registryResource = (registry['resources']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((entry) => entry['id'] == id);
        expect(registryResource['digest'], resource['digest']);
      }

      expect(release['legacy'], equals(registry['legacy']));
      expect((release['legacy']! as Map<String, Object?>)['history'], isNull);
      expect(
        (release['vectors']! as Map<String, Object?>)['environmentSet'],
        'first-phase-reader',
      );
    });
  });

  group('share protocol fixtures', () {
    test('samples round-trip and measurements match design table', () {
      final fixtures = _readJson('test/fixtures/share_protocol/samples.json');
      final samples = (fixtures['samples']! as List)
          .cast<Map<String, Object?>>();
      expect(samples.map((sample) => sample['id']), <String>[
        'A',
        'B',
        'C',
        'D',
        'E',
        'F',
        'G',
        'H',
        'I',
      ]);
      const expectedMeasurements = <String, List<int>>{
        'A': <int>[83, 70, 94, 128],
        'B': <int>[668, 286, 382, 416],
        'C': <int>[373, 222, 296, 330],
        'D': <int>[924, 413, 551, 585],
        'E': <int>[1070, 481, 642, 676],
        'F': <int>[409, 236, 315, 349],
        'G': <int>[404, 241, 322, 356],
        'H': <int>[949, 418, 558, 592],
        'I': <int>[1238, 590, 787, 821],
      };
      for (final sample in samples) {
        final id = '${sample['id']}';
        final token = '${sample['token']}';
        final rawJson = '${sample['rawJson']}';
        expect(_decodeTokenJson(token), rawJson, reason: id);
        final measurements = sample['measurements']! as Map<String, Object?>;
        expect(measurements['jsonBytes'], utf8.encode(rawJson).length);
        expect(
          measurements['rawDeflateBytes'],
          base64Url
              .decode('$token${'=' * ((4 - token.length % 4) % 4)}')
              .length,
        );
        expect(measurements['tokenChars'], token.length);
        expect(measurements['saveLinkBytes'], 34 + token.length);
        expect(
          <int>[
            measurements['jsonBytes']! as int,
            measurements['rawDeflateBytes']! as int,
            measurements['tokenChars']! as int,
            measurements['saveLinkBytes']! as int,
          ],
          expectedMeasurements[id],
          reason: id,
        );
        expect(sample['url'], 'https://s.ssbrunner.com/#s=$token');
        expect(sample['saveUrl'], 'https://s.ssbrunner.com/#s=$token&m=save');
        final expected = sample['expected']! as Map<String, Object?>;
        expect(expected['canForward'], isTrue);
        final operations = expected['operations']! as Map<String, Object?>;
        expect(
          operations.keys,
          containsAll(<String>['view', 'forward', 'savePoster', 'd', 's', 'c']),
        );
      }
      final sampleA = samples.first;
      expect(sampleA['token'], _fixedSampleAToken);
      final sampleI = samples.last;
      final tokenI = '${sampleI['token']}';
      expect(824 - tokenI.length, 37);
      final carrierI =
          (sampleI['expected']! as Map<String, Object?>)['carrier']!
              as Map<String, Object?>;
      expect(carrierI['saveTokenHeadroom'], 37);
    });

    test('mutation and strict fixtures decode or match reason codes', () {
      final registry = _readJson('protocol/share/registry.json');
      final protocol = registry['protocol']! as Map<String, Object?>;
      final reasonCodes = (protocol['reasonCodes']! as List)
          .cast<String>()
          .toSet();
      final mutations = _readJson(
        'test/fixtures/share_protocol/mutations.json',
      );
      final mutationCases = (mutations['cases']! as List)
          .cast<Map<String, Object?>>();
      expect(mutationCases.length, greaterThanOrEqualTo(15));
      for (final item in mutationCases) {
        final id = '${item['id']}';
        expect(_decodeTokenJson('${item['token']}'), item['mutatedRawJson']);
        final expected = item['expected']! as Map<String, Object?>;
        expect(expected['canForward'], isTrue, reason: id);
        final parse = expected['parse']! as Map<String, Object?>;
        expect(<String>[
          'supported',
          'partially_supported',
          'unsupported',
          'invalid',
        ], contains(parse['summary']));
        for (final raw in expected['diagnostics']! as List) {
          final diagnostic = raw! as Map<String, Object?>;
          expect('${diagnostic['path']}', startsWith('/'));
          expect(reasonCodes, contains(diagnostic['reason']), reason: id);
        }
      }

      final strict = _readJson(
        'test/fixtures/share_protocol/strict_inputs.json',
      );
      final strictCases = (strict['cases']! as List)
          .cast<Map<String, Object?>>();
      expect(strictCases, isNotEmpty);
      for (final item in strictCases) {
        final id = '${item['id']}';
        final expected = item['expected']! as Map<String, Object?>;
        final reason = '${expected['reason']}';
        if (reason == 'none') {
          expect(expected['forwardable'], isTrue, reason: id);
        } else {
          expect(reasonCodes, contains(reason), reason: id);
          expect('${expected['minimalErrorScope']}', startsWith('/'));
        }
        for (final operation in expected['affectedOperations']! as List) {
          expect(<String>[
            'view',
            'forward',
            'savePoster',
            'd',
            's',
            'c',
          ], contains(operation));
        }
      }
    });

    test('history stays read-only and runtime numbers stay fixed', () {
      final history = _readJson('test/fixtures/share_protocol/history.json');
      final registry = _readJson('protocol/share/registry.json');
      expect(history['executionAllowlist'], isEmpty);
      expect(history['legacyVectorIds'], <String>[
        'personal-run',
        'challenge-with-vs',
        'jidx-snp-india-vs-win',
        'v2-custom-pileup',
      ]);
      for (final raw in history['cases']! as List) {
        final item = raw! as Map<String, Object?>;
        final expected = item['expected']! as Map<String, Object?>;
        expect(expected['executable'], isFalse);
      }
      final legacy = registry['legacy']! as Map<String, Object?>;
      expect(
        legacy['baselineCommit'],
        'c3f9c09a330491a1a66c77d2bedf61db94e1cf59',
      );
      expect(legacy['executionAllowlist'], isEmpty);

      final runtime = _readJson('test/fixtures/share_protocol/runtime.json');
      final byId = <String, Map<String, Object?>>{};
      for (final raw in runtime['cases']! as List) {
        final item = raw as Map<String, Object?>;
        byId['${item['id']}'] = item;
      }
      final normal = byId['normal-draw-30']!;
      final draws = (normal['draws']! as List).cast<Map<String, Object?>>();
      expect(draws, hasLength(30));
      expect(draws.first['call'], 'K1AA');
      expect(draws.first['exchange'], 2826);
      expect(draws.last['call'], 'PY2AE');
      expect(draws.last['exchange'], 2683);
      expect(draws.map((draw) => draw['call']).toSet(), hasLength(30));
      final streams = normal['streams']! as Map<String, Object?>;
      final regionStream = streams['practice2.region']! as Map<String, Object?>;
      expect(regionStream['derivedInitial'], 1638362296);
      expect(regionStream['consumed'], 25);
      expect(regionStream['finalState'], 3329259037);

      final pool = byId['pool-and-pileup']!;
      expect(pool['steps'], hasLength(6));
      final phonics = byId['phonics-mixed-rx1-ru']!;
      expect(phonics['expectedDirectories'], <String>[
        'ICAO',
        'Number',
        'ICAO',
        'ICAO',
        'ICAO',
      ]);
      final fault = byId['fault-injection-checklist']!;
      expect(fault['scenarios'], hasLength(7));
    });

    test('generated artifacts contain no local paths or timestamps', () {
      for (final path in <String>[
        'lib/training/share_protocol/registry.g.dart',
        'deploy/cloudflare/share/public/protocol.generated.js',
        'deploy/cloudflare/share/public/protocol-manifest.json',
      ]) {
        final source = File(path).readAsStringSync();
        expect(source, isNot(contains('/Users/')), reason: path);
        expect(source, isNot(contains(Directory.current.path)), reason: path);
      }
      final indexHtml = File('deploy/cloudflare/share/public/index.html')
          .readAsStringSync();
      expect(indexHtml, contains('/protocol.generated.js'));
    });
  });
}
