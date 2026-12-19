import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/database/database_bootstrap_native.dart';

import '../../helpers/fake_path_provider.dart';

void main() {
  late AppLogger previousLogger;

  Directory createTempDirectory(String prefix) {
    final directory = Directory.systemTemp.createTempSync(prefix);
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    return directory;
  }

  String loggedLines() => log.diagnosticLines.join('\n');

  setUp(() {
    previousLogger = log;
    installLogger(AppLogger.memoryBacked());
    resetDatabaseBootstrapCache();
  });

  tearDown(() {
    resetDatabaseBootstrapCache();
    installLogger(previousLogger);
  });

  test('uses the preferred root without a warning', () async {
    final root = createTempDirectory('ssb_db_preferred');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[root.path],
      documentsProvider: () async => null,
    );

    expect(bootstrap.location?.directory, '${root.path}/db');
    expect(Directory('${bootstrap.location?.directory}').existsSync(), isTrue);
    expect(bootstrap.location?.path, endsWith('ssb_runner_database.sqlite'));
    expect(bootstrap.location?.fallbackIndex, 0);
    expect(bootstrap.location?.migratedFrom, isNull);
    expect(bootstrap.warning, isNull);
    expect(bootstrap.persistent, isTrue);
    expect(bootstrap.implementation, 'native-file');
    expect(loggedLines(), contains('msg="database directory resolved"'));
    expect(loggedLines(), isNot(contains('fallback folder')));
  });

  test('falls back to the next root when the first one is unusable', () async {
    final first = createTempDirectory('ssb_db_first');
    File('${first.path}/db').createSync();
    final second = createTempDirectory('ssb_db_second');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[first.path, second.path],
      documentsProvider: () async => null,
    );

    expect(bootstrap.location?.directory, '${second.path}/db');
    expect(bootstrap.location?.fallbackIndex, 1);
    expect(bootstrap.warning, contains('fallback folder'));
    expect(bootstrap.warning, isNot(contains('Could not migrate')));
    expect(loggedLines(), contains('msg="database directory unavailable"'));
  });

  test('migrates the legacy database with its companions', () async {
    final root = createTempDirectory('ssb_db_migrate');
    final documents = createTempDirectory('ssb_db_documents');
    final legacyDirectory = Directory('${documents.path}/ssb_runner/db')
      ..createSync(recursive: true);
    final source = File('${legacyDirectory.path}/ssb_runner_database.sqlite')
      ..writeAsStringSync('legacy');
    File('${source.path}-wal').writeAsStringSync('wal');
    File('${source.path}-shm').writeAsStringSync('shm');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[root.path],
      documentsProvider: () async => documents.path,
    );

    expect(bootstrap.location?.migratedFrom, source.path);
    expect(bootstrap.warning, isNull);
    expect(File('${bootstrap.location?.path}').readAsStringSync(), 'legacy');
    expect(File('${bootstrap.location?.path}-wal').readAsStringSync(), 'wal');
    expect(File('${bootstrap.location?.path}-shm').readAsStringSync(), 'shm');
    expect(loggedLines(), contains('msg="legacy database migrated"'));
  });

  test('skips the migration when the database already exists', () async {
    final root = createTempDirectory('ssb_db_exists');
    final documents = createTempDirectory('ssb_db_exists_documents');
    final legacyDirectory = Directory('${documents.path}/ssb_runner/db')
      ..createSync(recursive: true);
    final source = File('${legacyDirectory.path}/ssb_runner_database.sqlite')
      ..writeAsStringSync('legacy');
    Directory('${root.path}/db').createSync();
    final current = File('${root.path}/db/ssb_runner_database.sqlite')
      ..writeAsStringSync('current');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[root.path],
      documentsProvider: () async => documents.path,
    );

    expect(bootstrap.location?.migratedFrom, isNull);
    expect(bootstrap.warning, isNull);
    expect(current.readAsStringSync(), 'current');
    expect(source.readAsStringSync(), 'legacy');
    expect(loggedLines(), isNot(contains('legacy database migrated')));
  });

  test('does not migrate when the documents folder is unavailable', () async {
    final root = createTempDirectory('ssb_db_no_documents');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[root.path],
      documentsProvider: () async => null,
    );

    expect(bootstrap.location?.migratedFrom, isNull);
    expect(bootstrap.warning, isNull);
  });

  test('warns when the legacy copy fails', () async {
    final root = createTempDirectory('ssb_db_copy_failure');
    final documents = createTempDirectory('ssb_db_copy_failure_documents');
    final legacyDirectory = Directory('${documents.path}/ssb_runner/db')
      ..createSync(recursive: true);
    final source = File('${legacyDirectory.path}/ssb_runner_database.sqlite')
      ..writeAsStringSync('legacy');
    // A directory in the target position makes the copy impossible while the
    // database file itself still counts as missing.
    Directory('${root.path}/db/ssb_runner_database.sqlite')
        .createSync(recursive: true);

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[root.path],
      documentsProvider: () async => documents.path,
    );

    expect(bootstrap.location?.migratedFrom, source.path);
    expect(bootstrap.warning, contains('Could not migrate'));
    expect(loggedLines(), contains('msg="legacy database migration failed"'));
    expect(source.existsSync(), isTrue);
  });

  test('falls back to an in-memory database when no root is usable', () async {
    final base = createTempDirectory('ssb_db_in_memory');
    final blocker = File('${base.path}/blocked')..writeAsStringSync('x');

    final bootstrap = await ensureDatabaseReady(
      rootsProvider: () async => <String>[blocker.path],
      documentsProvider: () async => null,
    );

    expect(bootstrap.implementation, 'memory');
    expect(bootstrap.persistent, isFalse);
    expect(bootstrap.location?.path, isNull);
    expect(bootstrap.location?.directory, isNull);
    expect(bootstrap.warning, isNotNull);
    expect(loggedLines(), contains('in-memory database'));
  });

  test('caches the no-argument result until the cache is reset', () async {
    final support = createTempDirectory('ssb_db_cache_support');
    final temp = createTempDirectory('ssb_db_cache_temp');
    installFakePathProvider(
      supportPath: support.path,
      temporaryPath: temp.path,
    );

    final first = await ensureDatabaseReady();
    final second = await ensureDatabaseReady();

    expect(first.location?.directory, '${support.path}/db');
    expect(identical(first, second), isTrue);

    resetDatabaseBootstrapCache();
    final third = await ensureDatabaseReady();

    expect(identical(first, third), isFalse);
    expect(third.location?.directory, '${support.path}/db');

    final injectedRoot = createTempDirectory('ssb_db_cache_injected');
    final injected = await ensureDatabaseReady(
      rootsProvider: () async => <String>[injectedRoot.path],
    );

    expect(injected.location?.directory, '${injectedRoot.path}/db');
    expect(identical(injected, third), isFalse);
    expect(identical(await ensureDatabaseReady(), third), isTrue);
  });
}
