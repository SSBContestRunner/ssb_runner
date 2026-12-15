import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/database_bootstrap.dart' as bootstrap;
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/logging/logging_bootstrap.dart' as logging;
import 'package:ssb_runner/platform/database/database_health.dart' as health;
import 'package:ssb_runner/platform/exit/exit_flow.dart' show AsyncAction;

/// Storage, logging and catalogue loading.
@immutable
class AppRuntimeBootstrap {
  const new({
    this.storage = const AppStorageBootstrap(),
    this.logging = const AppLoggingBootstrap(),
    this.catalog = const AppCatalogBootstrap(),
  });

  final AppStorageBootstrap storage;
  final AppLoggingBootstrap logging;
  final AppCatalogBootstrap catalog;
}

/// The database instance and its startup probes.
@immutable
class AppStorageBootstrap {
  const new({
    this.createDatabase = AppDatabase.new,
    this.ensureDatabaseReady = bootstrap.ensureDatabaseReady,
    this.verifyDatabaseHealth = health.verifyDatabaseHealth,
  });

  /// Builds the single database instance shared by the providers, the startup
  /// health probe and the history backup entry.
  final AppDatabase Function() createDatabase;

  final Future<bootstrap.DatabaseBootstrap> Function() ensureDatabaseReady;

  final Future<health.DatabaseHealth> Function(AppDatabase database)
  verifyDatabaseHealth;
}

/// Logging bootstrap and flush.
@immutable
class AppLoggingBootstrap {
  const new({
    this.bootstrapLogging = logging.bootstrapLoggingAfterFirstFrame,
    this.flushLogs = logging.flushLogs,
  });

  final AsyncAction bootstrapLogging;
  final AsyncAction flushLogs;
}

/// Callsign and DXCC catalogues loaded during boot.
@immutable
class AppCatalogBootstrap {
  const new({
    this.createCallsignLoader = CallsignLoader.new,
    this.createDxccManager = _createDxccManager,
    this.databaseHealthTimeout = const Duration(seconds: 10),
  });

  final CallsignLoader Function() createCallsignLoader;

  final DxccManager Function(AppDatabase database) createDxccManager;

  /// Bound on the startup database health probe before failing as timed out.
  final Duration databaseHealthTimeout;
}

DxccManager _createDxccManager(AppDatabase database) =>
    DxccManager(database: database);
