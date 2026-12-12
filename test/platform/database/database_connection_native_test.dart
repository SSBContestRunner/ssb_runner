import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/database/database_bootstrap_native.dart';
import 'package:ssb_runner/platform/database/database_connection_native.dart';

import '../../helpers/fake_path_provider.dart';

void main() {
  late AppLogger previousLogger;
  late Directory root;

  Directory createTempDirectory(String prefix) {
    final directory = Directory.systemTemp.createTempSync(prefix);
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    return directory;
  }

  setUp(() {
    previousLogger = log;
    installLogger(AppLogger.memoryBacked());
    resetDatabaseBootstrapCache();
    root = createTempDirectory('ssb_db_connection');
  });

  tearDown(() {
    resetDatabaseBootstrapCache();
    installLogger(previousLogger);
  });

  test('opens the sqlite file under the resolved database directory', () async {
    final support = Directory('${root.path}/support');
    final temporary = Directory('${root.path}/temp');
    installFakePathProvider(
      supportPath: support.path,
      temporaryPath: temporary.path,
    );

    final database = AppDatabase(openPlatformDatabaseConnection());
    addTearDown(database.close);

    final row = await database.customSelect('SELECT 1 AS value').getSingle();
    expect(row.read<int>('value'), 1);

    expect(
      File('${support.path}/db/ssb_runner_database.sqlite').existsSync(),
      isTrue,
      reason: 'the preferred root has to hold the database file',
    );
    expect(
      Directory('${temporary.path}/db').existsSync(),
      isFalse,
      reason: 'the temporary root is only a fallback',
    );
    expect(
      log.diagnosticLines.join('\n'),
      contains('msg="database directory resolved"'),
    );
  });

  test('opens an in-memory database when no directory is usable', () async {
    final database = AppDatabase(
      openPlatformDatabaseConnection(
        bootstrapProvider: () async =>
            const DatabaseBootstrap.inMemory(warning: 'no writable root'),
      ),
    );
    addTearDown(database.close);

    final row = await database.customSelect('SELECT 1 AS value').getSingle();
    expect(row.read<int>('value'), 1);
    expect(root.listSync(), isEmpty);
  });
}
