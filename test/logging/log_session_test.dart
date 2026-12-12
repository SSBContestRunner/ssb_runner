import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ssb_runner/logging/log_location.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/platform/environment/environment.dart';

const LogLocation _location = LogLocation(
  path: '/tmp/ssb-runner/logs',
  fallbackIndex: 1,
);

const EnvironmentSnapshot _environment = EnvironmentSnapshot(
  headerLines: <String>['runtime=native', 'os=macOS 15.0'],
  fields: <String, Object?>{'runtime': 'native'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    LogSession.location = null;
    LogSession.headerLines = const <String>[];
  });

  test(
    'buildSessionHeader records the app metadata and log directory',
    () async {
      final lines = await buildSessionHeader(
        location: _location,
        environment: _environment,
        packageInfo: PackageInfo(
          appName: 'SSB Runner',
          packageName: 'com.example.ssb_runner',
          version: '1.2.3',
          buildNumber: '42',
        ),
      );

      expect(lines, <String>[
        'app=com.example.ssb_runner version=1.2.3+42',
        'runtime=native',
        'os=macOS 15.0',
        'log_dir=/tmp/ssb-runner/logs fallback_index=1',
      ]);
      // The same facts are reused by the diagnostic export.
      expect(LogSession.headerLines, lines);
      expect(LogSession.location?.path, '/tmp/ssb-runner/logs');
      expect(LogSession.location?.fallbackIndex, 1);
    },
  );

  test('buildSessionHeader falls back when package info is missing', () async {
    final lines = await buildSessionHeader(
      location: _location,
      environment: _environment,
    );

    expect(lines.first, 'app=ssb_runner version=unknown+');
    expect(lines.last, 'log_dir=/tmp/ssb-runner/logs fallback_index=1');
    expect(LogSession.headerLines, lines);
  });

  test('readPackageInfo reports unavailable then reads the metadata', () async {
    // No mock values are installed yet, so the platform channel is missing.
    expect(await readPackageInfo(), isNull);

    PackageInfo.setMockInitialValues(
      appName: 'SSB Runner',
      packageName: 'com.example.ssb_runner',
      version: '9.9.9',
      buildNumber: '999',
      buildSignature: '',
    );

    final info = await readPackageInfo();
    expect(info?.packageName, 'com.example.ssb_runner');
    expect(info?.version, '9.9.9');
    expect(info?.buildNumber, '999');
  });
}
