import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/database/database_info.dart';
import 'package:ssb_runner/platform/database/database_status.dart';

void main() {
  group('DatabaseBootstrap', () {
    test('native defaults describe a persistent file', () {
      const bootstrap = DatabaseBootstrap(
        directory: '/data/db',
        path: '/data/db/ssb_runner_database.sqlite',
        fallbackIndex: 2,
      );

      expect(bootstrap.directory, '/data/db');
      expect(bootstrap.path, '/data/db/ssb_runner_database.sqlite');
      expect(bootstrap.fallbackIndex, 2);
      expect(bootstrap.migratedFrom, isNull);
      expect(bootstrap.warning, isNull);
      expect(bootstrap.implementation, 'native-file');
      expect(bootstrap.persistent, isTrue);
      expect(bootstrap.quota, isNull);
      expect(bootstrap.usage, isNull);
    });

    test('in-memory keeps the warning but drops every path', () {
      const bootstrap = DatabaseBootstrap.inMemory(warning: 'no writable root');

      expect(bootstrap.directory, isNull);
      expect(bootstrap.path, isNull);
      expect(bootstrap.fallbackIndex, -1);
      expect(bootstrap.migratedFrom, isNull);
      expect(bootstrap.warning, 'no writable root');
      expect(bootstrap.implementation, 'memory');
      expect(bootstrap.persistent, isFalse);
      expect(bootstrap.quota, isNull);
      expect(bootstrap.usage, isNull);
    });

    test('web reports browser storage metadata without a filesystem path', () {
      const bootstrap = DatabaseBootstrap.web(
        implementation: 'opfs',
        persistent: true,
        quota: 1024,
        usage: 256,
        warning: 'storage is full',
      );

      expect(bootstrap.directory, isNull);
      expect(bootstrap.path, isNull);
      expect(bootstrap.fallbackIndex, -1);
      expect(bootstrap.migratedFrom, isNull);
      expect(bootstrap.implementation, 'opfs');
      expect(bootstrap.persistent, isTrue);
      expect(bootstrap.quota, 1024);
      expect(bootstrap.usage, 256);
      expect(bootstrap.warning, 'storage is full');
    });
  });

  group('DatabaseStorageStatus', () {
    test('defaults describe a non-browser storage', () {
      const status = DatabaseStorageStatus();

      expect(status.applicable, isFalse);
      expect(status.persistent, isFalse);
      expect(status.implementation, isEmpty);
      expect(status.quota, isNull);
      expect(status.usage, isNull);
      expect(status.usedFraction, isNull);
    });

    test('usedFraction is unknown without a usable quota and usage', () {
      expect(const DatabaseStorageStatus(quota: 100).usedFraction, isNull);
      expect(const DatabaseStorageStatus(usage: 100).usedFraction, isNull);
      expect(
        const DatabaseStorageStatus(quota: 0, usage: 100).usedFraction,
        isNull,
        reason: 'a zero quota cannot be divided by',
      );
      expect(
        const DatabaseStorageStatus(quota: -1, usage: 100).usedFraction,
        isNull,
      );
    });

    test('usedFraction reports the share of the quota in use', () {
      expect(
        const DatabaseStorageStatus(quota: 200, usage: 50).usedFraction,
        0.25,
      );
      expect(
        const DatabaseStorageStatus(
          applicable: true,
          persistent: true,
          implementation: 'opfs',
          quota: 100,
          usage: 100,
        ).usedFraction,
        1,
      );
    });
  });

  group('DatabaseHealth', () {
    test('is ok when no error was recorded', () {
      const health = DatabaseHealth(implementation: 'native-file');

      expect(health.ok, isTrue);
      expect(health.error, isNull);
      expect(health.implementation, 'native-file');
      expect(health.persistent, isTrue);
    });

    test('is not ok when an error was recorded', () {
      const health = DatabaseHealth(error: 'disk full', persistent: false);

      expect(health.ok, isFalse);
      expect(health.error, 'disk full');
      expect(health.implementation, isEmpty);
      expect(health.persistent, isFalse);
    });
  });
}
