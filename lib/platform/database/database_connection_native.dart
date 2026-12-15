import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:ssb_runner/platform/database/database_bootstrap_native.dart';

/// Opens the database in the directory resolved by [ensureDatabaseReady], or
/// in memory when no writable directory exists.
///
/// [bootstrapProvider] is the resolution seam: it defaults to
/// [ensureDatabaseReady], so production behaviour is unchanged
/// (docs/design/test_coverage_95_design.md §3).
DatabaseConnection openPlatformDatabaseConnection({
  @visibleForTesting Future<DatabaseBootstrap> Function()? bootstrapProvider,
}) => DatabaseConnection.delayed(
  _connect(bootstrapProvider ?? ensureDatabaseReady),
);

Future<DatabaseConnection> _connect(
  Future<DatabaseBootstrap> Function() resolveBootstrap,
) async {
  final bootstrap = await resolveBootstrap();
  final path = bootstrap.location?.path;

  if (path == null) {
    return DatabaseConnection(NativeDatabase.memory());
  }

  return driftDatabase(
    name: 'ssb_runner_database',
    native: DriftNativeOptions(databasePath: () async => path),
  );
}
