import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/database/database_info.dart';

void main() {
  test('the default bootstrap describes a persistent native file', () {
    const bootstrap = DatabaseBootstrap(
      location: DatabaseLocation(
        directory: '/tmp/ssb',
        path: '/tmp/ssb/history.sqlite',
      ),
    );

    expect(bootstrap.implementation, 'native-file');
    expect(bootstrap.persistent, isTrue);
    expect(bootstrap.location?.fallbackIndex, 0);
    expect(bootstrap.location?.migratedFrom, isNull);
    expect(bootstrap.estimate, isNull);
  });

  test('the in-memory bootstrap has no path and is never persistent', () {
    const bootstrap = DatabaseBootstrap.inMemory(warning: 'no storage');

    expect(bootstrap.location, isNull);
    expect(bootstrap.implementation, 'memory');
    expect(bootstrap.persistent, isFalse);
    expect(bootstrap.warning, 'no storage');
  });

  test('the web bootstrap carries browser quota metadata', () {
    const bootstrap = DatabaseBootstrap.web(
      implementation: 'opfs',
      persistent: true,
      estimate: (quota: 1024, usage: 512),
    );

    expect(bootstrap.location, isNull);
    expect(bootstrap.implementation, 'opfs');
    expect(bootstrap.persistent, isTrue);
    expect(bootstrap.estimate?.quota, 1024);
    expect(bootstrap.estimate?.usage, 512);
  });
}
