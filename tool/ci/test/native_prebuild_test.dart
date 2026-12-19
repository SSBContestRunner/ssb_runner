import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/native_prebuild.dart';
import 'package:test/test.dart';

String _pubspec({String tag = 'v1.1.1'}) =>
    '''
name: app
hooks:
  user_defines:
    flutter_soloud:
      prebuild_tag: $tag
''';

List<int> _elfHeader({int machine = 62}) => <int>[
  0x7f,
  0x45,
  0x4c,
  0x46,
  2,
  1,
  1,
  0,
  ...List<int>.filled(8, 0),
  1,
  0,
  machine & 0xff,
  (machine >> 8) & 0xff,
  1,
  0,
];

void _write(String root, String path, List<int> bytes) {
  final file = File(p.join(root, path));
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}

void _writeText(String root, String path, String content) {
  final file = File(p.join(root, path));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

void main() {
  group('pinned prebuild configuration', () {
    test('reads a pinned tag and rejects latest or missing', () async {
      final repo = await Directory.systemTemp.createTemp('prebuild_pin_');
      addTearDown(() => repo.deleteSync(recursive: true));
      _writeText(repo.path, 'pubspec.yaml', _pubspec());
      expect(readPinnedPrebuildTag(repo.path), 'v1.1.1');

      _writeText(repo.path, 'pubspec.yaml', _pubspec(tag: 'latest'));
      expect(() => readPinnedPrebuildTag(repo.path), throwsFormatException);
      _writeText(repo.path, 'pubspec.yaml', 'name: app\n');
      expect(() => readPinnedPrebuildTag(repo.path), throwsFormatException);
    });

    test('locates the plugin through the resolved package config', () async {
      final repo = await Directory.systemTemp.createTemp('prebuild_config_');
      addTearDown(() => repo.deleteSync(recursive: true));
      final plugin = Directory(p.join(repo.path, 'plugins', 'flutter_soloud'))
        ..createSync(recursive: true);
      _writeText(
        repo.path,
        '.dart_tool/package_config.json',
        jsonEncode(<String, Object?>{
          'configVersion': 2,
          'packages': <Map<String, Object?>>[
            <String, Object?>{
              'name': 'flutter_soloud',
              'rootUri': '../plugins/flutter_soloud',
              'packageUri': 'lib/',
            },
          ],
        }),
      );
      expect(
        p.normalize(locateFlutterSoloudRoot(repo.path)),
        p.normalize(plugin.path),
      );
    });
  });

  group('installed Xiph prebuild validation', () {
    late Directory repo;
    late String pluginRoot;

    Future<void> createLayout({
      String tag = 'v1.1.1',
      String marker = 'v1.1.1',
      bool includeMarker = true,
      bool includeLibrary = true,
      int machine = 62,
    }) async {
      repo = await Directory.systemTemp.createTemp('prebuild_layout_');
      addTearDown(() => repo.deleteSync(recursive: true));
      _writeText(repo.path, 'pubspec.yaml', _pubspec(tag: tag));
      pluginRoot = p.join(repo.path, 'plugins', 'flutter_soloud');
      _writeText(
        repo.path,
        '.dart_tool/package_config.json',
        jsonEncode(<String, Object?>{
          'configVersion': 2,
          'packages': <Map<String, Object?>>[
            <String, Object?>{
              'name': 'flutter_soloud',
              'rootUri': '../plugins/flutter_soloud',
              'packageUri': 'lib/',
            },
          ],
        }),
      );
      final prebuild = '$pluginRoot/.dart_tool/flutter_soloud/xiph/prebuild';
      _writeText(
        repo.path,
        '$prebuild/flutter_soloud_prebuild_version.txt',
        '$marker\n',
      );
      if (includeMarker) {
        _writeText(
          repo.path,
          '$prebuild/include/flutter_soloud_prebuild_installed.txt',
          '$marker\n',
        );
        _writeText(
          repo.path,
          '$prebuild/linux/x64/flutter_soloud_prebuild_installed.txt',
          '$marker\n',
        );
      }
      for (final header in <String>[
        'ogg/ogg.h',
        'ogg/config_types.h',
        'vorbis/codec.h',
        'opus/opus.h',
        'FLAC/all.h',
      ]) {
        _writeText(repo.path, '$prebuild/include/$header', 'header\n');
      }
      for (final lib in <String>[
        'FLAC',
        'opus',
        'vorbisfile',
        'vorbisenc',
        'vorbis',
        'ogg',
      ]) {
        _write(
          repo.path,
          '$prebuild/linux/x64/lib$lib.so',
          includeLibrary ? _elfHeader(machine: machine) : <int>[],
        );
      }
    }

    test('accepts the upstream layout and computes a stable digest', () async {
      await createLayout();
      final first = validatePrebuild(
        repoRoot: repo.path,
        target: const PrebuildTarget(os: 'linux', arch: 'x64'),
        expectedDigests: const <String, String>{},
      );
      expect(first.valid, isTrue, reason: first.errors.join('; '));
      expect(first.tag, 'v1.1.1');
      expect(first.fileCount, 14);
      expect(first.digest, matches(RegExp(r'^[0-9a-f]{64}$')));
      final second = validatePrebuild(
        repoRoot: repo.path,
        target: const PrebuildTarget(os: 'linux', arch: 'x64'),
        expectedDigests: const <String, String>{},
      );
      expect(second.digest, first.digest);
    });

    test('reports wrong marker tag and lists the stale paths', () async {
      await createLayout(marker: 'latest');
      final result = validatePrebuild(
        repoRoot: repo.path,
        target: const PrebuildTarget(os: 'linux', arch: 'x64'),
        expectedDigests: const <String, String>{},
      );
      expect(result.valid, isFalse);
      expect(result.errors.join(), contains('latest'));
    });

    test('lists missing headers and libraries as stale inputs', () async {
      await createLayout();
      final prebuild = '$pluginRoot/.dart_tool/flutter_soloud/xiph/prebuild';
      File(p.join(repo.path, '$prebuild/include/opus/opus.h')).deleteSync();
      File(p.join(repo.path, '$prebuild/linux/x64/libogg.so')).deleteSync();
      final result = validatePrebuild(
        repoRoot: repo.path,
        target: const PrebuildTarget(os: 'linux', arch: 'x64'),
        expectedDigests: const <String, String>{},
      );
      expect(result.valid, isFalse);
      expect(result.staleInputs.join(), contains('opus/opus.h'));
      expect(result.staleInputs.join(), contains('libogg.so'));
    });

    test(
      'rejects a prebuild whose digest differs from the pinned value',
      () async {
        await createLayout();
        final result = validatePrebuild(
          repoRoot: repo.path,
          target: const PrebuildTarget(os: 'linux', arch: 'x64'),
          expectedDigests: const <String, String>{
            'v1.1.1/linux/x64': '0000000000000000000000000000000000000000000000000000000000000000',
          },
        );
        expect(result.valid, isFalse);
        expect(result.errors.join(), contains('does not match pinned digest'));
      },
    );

    test('rejects a library built for the wrong architecture', () async {
      await createLayout(machine: 183);
      final result = validatePrebuild(
        repoRoot: repo.path,
        target: const PrebuildTarget(os: 'linux', arch: 'x64'),
        expectedDigests: const <String, String>{},
      );
      expect(result.valid, isFalse);
      expect(result.errors.join(), contains('wrong ELF architecture'));
    });
  });

  group('hook cache observation', () {
    late Directory repo;

    setUp(() async {
      repo = await Directory.systemTemp.createTemp('hook_observe_');
      final hooks = p.join(repo.path, '.dart_tool', 'hooks_runner');
      _writeText(repo.path, '$hooks/flutter_soloud/a1/output.json', '{}');
      _writeText(repo.path, '$hooks/flutter_soloud/a1/.lock', 'lock');
    });

    tearDown(() => repo.deleteSync(recursive: true));

    test('ignores lock changes and detects changed build records', () async {
      final before = snapshotHookState(repo.path);
      _writeText(
        repo.path,
        '${p.join(repo.path, '.dart_tool', 'hooks_runner')}/'
            'flutter_soloud/a1/.lock',
        'different-lock',
      );
      final lockOnly = snapshotHookState(repo.path);
      expect(changedHookRecords(before, lockOnly), isEmpty);

      _writeText(
        repo.path,
        '${p.join(repo.path, '.dart_tool', 'hooks_runner')}/'
            'flutter_soloud/a1/output.json',
        '{"changed":true}',
      );
      final rebuilt = snapshotHookState(repo.path);
      expect(changedHookRecords(before, rebuilt), <String>[
        'flutter_soloud/a1/output.json',
      ]);
    });

    test('reads stale inputs from dependency hash records', () async {
      final hashFile = p.join(
        repo.path,
        '.dart_tool',
        'hooks_runner',
        'flutter_soloud',
        'a1',
        'dependencies.dependencies_hash_file.json',
      );
      _writeText(
        repo.path,
        hashFile,
        jsonEncode(<String, Object?>{
          'file_system': <Map<String, Object?>>[
            <String, Object?>{'path': '/tmp/stale.h', 'hash': 1},
            <String, Object?>{'path': '/tmp/good.h', 'hash': 123},
          ],
          'environment': <Map<String, Object?>>[
            <String, Object?>{'key': 'TMPDIR', 'hash': 1},
          ],
        }),
      );
      final stale = staleHookInputs(repo.path);
      expect(stale, contains('/tmp/stale.h'));
      expect(stale, contains('env:TMPDIR'));
      expect(stale, isNot(contains('/tmp/good.h')));
    });
  });
}
