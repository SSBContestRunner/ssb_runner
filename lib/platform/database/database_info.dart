/// Where the native database file lives.
class DatabaseLocation {
  const new({
    required this.directory,
    required this.path,
    this.fallbackIndex = 0,
    this.migratedFrom,
  });

  /// Directory holding the database file.
  final String directory;

  /// Full path of the database file.
  final String path;

  /// Index of the storage root that was used, 0 being the preferred one.
  final int fallbackIndex;

  /// Legacy database copied into [directory], when a migration ran.
  final String? migratedFrom;
}

/// What the database layer needs to open storage, plus anything the UI should
/// tell the user about history not being where they expect it.
class DatabaseBootstrap {
  const new({
    required this.location,
    this.warning,
    this.implementation = 'native-file',
    this.persistent = true,
  }) : estimate = null;

  const new inMemory({required this.warning})
    : location = null,
      implementation = 'memory',
      persistent = false,
      estimate = null;

  /// Browser storage metadata. The location is null because the database lives
  /// in OPFS or IndexedDB, not in a filesystem path.
  const new web({
    required this.implementation,
    this.warning,
    this.persistent = false,
    this.estimate,
  }) : location = null;

  /// The file the database lives in; `null` for web or in-memory storage.
  final DatabaseLocation? location;

  /// User-facing message. Startup is never blocked on it.
  final String? warning;

  /// Storage implementation name recorded in the log.
  final String implementation;

  /// Whether the browser granted persistent storage. Always true natively.
  final bool persistent;

  /// `navigator.storage.estimate()` reading, when the browser reported one.
  final ({int? quota, int? usage})? estimate;
}
