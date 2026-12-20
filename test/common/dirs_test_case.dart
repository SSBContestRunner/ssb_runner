import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/dirs.dart';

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

  String executableRoot() => File(Platform.resolvedExecutable).parent.path;

  group('appDataRoots', () {
    test('prefers support, then temp, then the executable folder', () async {
      final support = createTempDirectory('ssb_dirs_support');
      final temp = createTempDirectory('ssb_dirs_temp');
      installFakePathProvider(
        supportPath: support.path,
        temporaryPath: temp.path,
      );

      final roots = await appDataRoots();

      expect(roots, <String>[support.path, temp.path, executableRoot()]);
    });

    test('skips the support directory when the provider throws', () async {
      final temp = createTempDirectory('ssb_dirs_no_support');
      installFakePathProvider(
        temporaryPath: temp.path,
        supportError: Exception('support unavailable'),
      );

      final roots = await appDataRoots();

      expect(roots, <String>[temp.path, executableRoot()]);
    });

    test('skips the temporary directory when the provider throws', () async {
      final support = createTempDirectory('ssb_dirs_no_temp');
      installFakePathProvider(
        supportPath: support.path,
        temporaryError: Exception('temp unavailable'),
      );

      final roots = await appDataRoots();

      expect(roots, <String>[support.path, executableRoot()]);
    });
  });

  group('documentsPath', () {
    test('returns the documents directory', () async {
      final documents = createTempDirectory('ssb_dirs_documents');
      installFakePathProvider(documentsPath: documents.path);

      expect(await documentsPath(), documents.path);
    });

    test('returns null when the provider throws', () async {
      installFakePathProvider(
        documentsError: Exception('documents unavailable'),
      );

      expect(await documentsPath(), isNull);
    });
  });

  group('prepareDirectory', () {
    test('creates a missing directory and proves it is writable', () async {
      final base = createTempDirectory('ssb_dirs_prepare');
      final path = '${base.path}/nested/db';

      final prepared = await prepareDirectory(path, 2);

      expect(prepared, isNotNull);
      expect(prepared!.path, path);
      expect(prepared.fallbackIndex, 2);
      expect(Directory(path).existsSync(), isTrue);
      expect(File('$path/.write_probe').existsSync(), isFalse);
    });

    test('accepts an existing directory', () async {
      final base = createTempDirectory('ssb_dirs_prepare_existing');
      final directory = Directory('${base.path}/db')..createSync();

      final prepared = await prepareDirectory(directory.path, 0);

      expect(prepared?.path, directory.path);
      expect(prepared?.fallbackIndex, 0);
    });

    test('returns null when the path is a regular file', () async {
      final base = createTempDirectory('ssb_dirs_prepare_file');
      final file = File('${base.path}/blocker')..writeAsStringSync('x');

      expect(await prepareDirectory(file.path, 0), isNull);
    });
  });

  group('describeDirectory', () {
    test('describes a directory', () async {
      final base = createTempDirectory('ssb_dirs_describe_dir');

      final description = await describeDirectory(base.path);

      expect(description['path'], base.path);
      expect(description['type'], 'directory');
      expect(description['followed_type'], 'directory');
      expect(description['resolved'], isA<String>());
      expect(
        description['resolved'],
        startsWith(Directory.systemTemp.resolveSymbolicLinksSync()),
      );
      expect(description.containsKey('resolve_error'), isFalse);
    });

    test('describes a regular file', () async {
      final base = createTempDirectory('ssb_dirs_describe_file');
      final file = File('${base.path}/plain.txt')..writeAsStringSync('x');

      final description = await describeDirectory(file.path);

      expect(description['type'], 'file');
      expect(description['followed_type'], 'file');
    });

    test('reports a dangling link as an unresolved link', () async {
      final base = createTempDirectory('ssb_dirs_describe_dangling');
      final link = Link('${base.path}/dangling')
        ..createSync('${base.path}/missing-target');

      final description = await describeDirectory(link.path);

      expect(description['type'], 'link');
      expect(description['followed_type'], 'notFound');
      expect(description['resolve_error'], isA<String>());
    });

    test('resolves a link to a directory', () async {
      final base = createTempDirectory('ssb_dirs_describe_link');
      final target = Directory('${base.path}/target')..createSync();
      final link = Link('${base.path}/alias')..createSync(target.path);

      final description = await describeDirectory(link.path);

      expect(description['type'], 'link');
      expect(description['followed_type'], 'directory');
      expect(description['resolved'], await target.resolveSymbolicLinks());
    });
  });
}
