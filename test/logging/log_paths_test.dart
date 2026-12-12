import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/log_paths.dart';

import '../helpers/fake_path_provider.dart';

void main() {
  Directory createTempDirectory(String prefix) {
    final directory = Directory.systemTemp.createTempSync(prefix);
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    return directory;
  }

  group('homeDirectoryCandidates', () {
    test('reads HOME', () {
      expect(
        homeDirectoryCandidates(
          environment: <String, String>{'HOME': '/Users/live'},
        ),
        <String>{'/Users/live'},
      );
    });

    test('reads USERPROFILE', () {
      expect(
        homeDirectoryCandidates(
          environment: <String, String>{'USERPROFILE': r'C:\Users\win'},
        ),
        <String>{r'C:\Users\win'},
      );
    });

    test('derives the user directories and the SystemDrive spelling', () {
      final candidates = homeDirectoryCandidates(
        environment: <String, String>{'USER': 'alice', 'SystemDrive': 'D:'},
      );

      expect(candidates, <String>{
        '/Users/alice',
        '/home/alice',
        r'D:\Users\alice',
      });
    });

    test('falls back to USERNAME when USER is absent', () {
      final candidates = homeDirectoryCandidates(
        environment: <String, String>{'USERNAME': 'bob'},
      );

      expect(candidates, <String>{'/Users/bob', '/home/bob'});
    });

    test('ignores empty values', () {
      final candidates = homeDirectoryCandidates(
        environment: const <String, String>{
          'HOME': '',
          'USERPROFILE': '',
          'USER': '',
          'USERNAME': '',
          'SystemDrive': '',
        },
      );

      expect(candidates, isEmpty);
    });

    test('yields nothing without environment entries', () {
      expect(
        homeDirectoryCandidates(environment: const <String, String>{}),
        isEmpty,
      );
    });
  });

  group('resolveLogDirectory', () {
    test('creates and uses the support directory first', () async {
      final base = createTempDirectory('ssb_log_paths_support');
      installFakePathProvider(
        supportPath: '${base.path}/support',
        temporaryPath: '${base.path}/temp',
      );

      final location = await resolveLogDirectory();

      expect(location.path, '${base.path}/support/log');
      expect(location.fallbackIndex, 0);
      expect(Directory(location.path).existsSync(), isTrue);
      expect(File('${location.path}/.write_probe').existsSync(), isFalse);
    });

    test('falls back to the temporary directory when support fails', () async {
      final base = createTempDirectory('ssb_log_paths_temp');
      installFakePathProvider(
        temporaryPath: '${base.path}/temp',
        supportError: Exception('support unavailable'),
      );

      final location = await resolveLogDirectory();

      expect(location.path, '${base.path}/temp/ssb_runner/log');
      // With the support directory gone, the temporary directory is the first
      // remaining candidate.
      expect(location.fallbackIndex, 0);
    });

    test('skips a support directory that cannot be written', () async {
      final base = createTempDirectory('ssb_log_paths_readonly');
      final support = Directory('${base.path}/support')..createSync();
      // The probe file cannot be created inside a directory without the write
      // bit, which is how an install under Program Files behaves.
      Process.runSync('chmod', <String>['0555', support.path]);
      addTearDown(
        () => Process.runSync('chmod', <String>['0755', support.path]),
      );
      installFakePathProvider(
        supportPath: support.path,
        temporaryPath: '${base.path}/temp',
      );

      final location = await resolveLogDirectory();

      expect(location.path, '${base.path}/temp/ssb_runner/log');
      expect(location.fallbackIndex, 1);
    });

    test('falls back next to the working directory when all fail', () async {
      final base = createTempDirectory('ssb_log_paths_none');
      final blockedSupport = File('${base.path}/support')
        ..writeAsStringSync('not a directory');
      final blockedTemp = File('${base.path}/temp')
        ..writeAsStringSync('not a directory');
      installFakePathProvider(
        supportPath: blockedSupport.path,
        temporaryPath: blockedTemp.path,
      );
      // The last candidate sits next to the executable. A directory where the
      // probe file belongs makes the writability check fail without depending
      // on the permissions of the install folder.
      final executableLog = Directory(
        '${File(Platform.resolvedExecutable).parent.path}/log',
      );
      final probe = Directory('${executableLog.path}/.write_probe');
      var createdLogDirectory = false;
      var createdProbeDirectory = false;
      try {
        if (!executableLog.existsSync()) {
          executableLog.createSync(recursive: true);
          createdLogDirectory = true;
        }
        final probeType = FileSystemEntity.typeSync(probe.path);
        if (probeType == FileSystemEntityType.file) {
          File(probe.path).deleteSync();
        }
        if (probeType != FileSystemEntityType.directory) {
          probe.createSync();
          createdProbeDirectory = true;
        }
      } on FileSystemException {
        // A read-only install folder blocks the candidate on its own.
      }
      addTearDown(() {
        if (createdProbeDirectory && probe.existsSync()) {
          probe.deleteSync();
        }
        if (createdLogDirectory && executableLog.existsSync()) {
          executableLog.deleteSync();
        }
      });

      final location = await resolveLogDirectory();

      expect(location.path, '${Directory.current.path}/log');
      expect(location.fallbackIndex, 3);
    });
  });

  test('initializePathRedaction registers the process home directories', () {
    expect(initializePathRedaction, returnsNormally);
  });
}
