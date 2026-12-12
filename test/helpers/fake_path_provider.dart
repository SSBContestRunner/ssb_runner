import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Hand-written path provider that answers with directories chosen by the
/// test instead of the host machine.
class FakePathProviderPlatform extends PathProviderPlatform {
  new({
    this.supportPath,
    this.temporaryPath,
    this.documentsPath,
    this.supportError,
    this.temporaryError,
    this.documentsError,
  });

  String? supportPath;
  String? temporaryPath;
  String? documentsPath;

  /// When set, the matching accessor throws instead of returning a path.
  Exception? supportError;
  Exception? temporaryError;
  Exception? documentsError;

  int supportCalls = 0;
  int temporaryCalls = 0;
  int documentsCalls = 0;

  @override
  Future<String?> getApplicationSupportPath() async {
    supportCalls++;
    final error = supportError;
    if (error != null) {
      throw error;
    }
    return supportPath;
  }

  @override
  Future<String?> getTemporaryPath() async {
    temporaryCalls++;
    final error = temporaryError;
    if (error != null) {
      throw error;
    }
    return temporaryPath;
  }

  @override
  Future<String?> getApplicationDocumentsPath() async {
    documentsCalls++;
    final error = documentsError;
    if (error != null) {
      throw error;
    }
    return documentsPath;
  }
}

/// Installs a [FakePathProviderPlatform] for the current test and restores the
/// previous instance when the test ends.
FakePathProviderPlatform installFakePathProvider({
  String? supportPath,
  String? temporaryPath,
  String? documentsPath,
  Exception? supportError,
  Exception? temporaryError,
  Exception? documentsError,
}) {
  final previous = PathProviderPlatform.instance;
  final fake = FakePathProviderPlatform(
    supportPath: supportPath,
    temporaryPath: temporaryPath,
    documentsPath: documentsPath,
    supportError: supportError,
    temporaryError: temporaryError,
    documentsError: documentsError,
  );
  PathProviderPlatform.instance = fake;
  addTearDown(() => PathProviderPlatform.instance = previous);
  return fake;
}
