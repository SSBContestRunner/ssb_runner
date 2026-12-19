import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/credential_file_ports.dart';

void main() {
  test('production file ports create parents and round-trip bytes', () async {
    final root = Directory.systemTemp.createTempSync('leaderboard_creds');
    addTearDown(() {
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
    });
    const ports = CredentialFilePorts();
    final path = '${root.path}/nested/leaderboard_credential.bin';

    await ports.ensureParent(path);
    expect(Directory('${root.path}/nested').existsSync(), isTrue);
    expect(await ports.read(path), isNull);

    await ports.write(path, Uint8List.fromList(<int>[1, 2, 3]));
    expect(await ports.read(path), <int>[1, 2, 3]);

    await ports.delete(path);
    expect(File(path).existsSync(), isFalse);

    await ports.delete(path);
    expect(File(path).existsSync(), isFalse);
  });
}
