/// Interface of the private cache backing downloads and runtime state.
abstract interface class UpdateFileSink {
  Future<void> write(List<int> chunk);
  Future<void> close();
}

/// Private filesystem abstraction for the update client.
abstract interface class UpdateFileStore {
  /// Absolute path of [relativePath] for passing to the OS installer.
  String absolutePath(String relativePath);

  Future<int> length(String relativePath);
  Future<String?> readText(String relativePath);
  Future<void> writeTextAtomic(String relativePath, String content);
  Future<UpdateFileSink> openWrite(String relativePath, {required bool append});

  /// Opens [relativePath] for streaming reads.
  Future<Stream<List<int>>> openRead(String relativePath);
  Future<void> rename(String fromRelative, String toRelative);
  Future<void> delete(String relativePath);
}
