import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/database/database_info.dart';

void main() {
  test('the default bootstrap describes a persistent native file', () {
    const bootstrap = DatabaseBootstrap(
      directory: '/tmp/ssb',
      path: '/tmp/ssb/history.sqlite',
      fallbackIndex: 0,
    );

    expect(bootstrap.implementation, 'native-file');
    expect(bootstrap.persistent, isTrue);
    expect(bootstrap.fallbackIndex, 0);
    expect(bootstrap.migratedFrom, isNull);
    expect(bootstrap.quota, isNull);
    expect(bootstrap.usage, isNull);
  });

  test('the in-memory bootstrap has no path and is never persistent', () {
    const bootstrap = DatabaseBootstrap.inMemory(warning: 'no storage');

    expect(bootstrap.directory, isNull);
    expect(bootstrap.path, isNull);
    expect(bootstrap.fallbackIndex, -1);
    expect(bootstrap.implementation, 'memory');
    expect(bootstrap.persistent, isFalse);
    expect(bootstrap.warning, 'no storage');
  });

  test('the web bootstrap carries browser quota metadata', () {
    const bootstrap = DatabaseBootstrap.web(
      implementation: 'opfs',
      persistent: true,
      quota: 1024,
      usage: 512,
    );

    expect(bootstrap.directory, isNull);
    expect(bootstrap.path, isNull);
    expect(bootstrap.fallbackIndex, -1);
    expect(bootstrap.implementation, 'opfs');
    expect(bootstrap.persistent, isTrue);
    expect(bootstrap.quota, 1024);
    expect(bootstrap.usage, 512);
  });
}
