import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/logging/logging_bootstrap.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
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
    this.ensureDatabaseReady = _ensureDatabaseReady,
    this.verifyDatabaseHealth = _verifyDatabaseHealth,
  });

  /// Builds the single database instance shared by the providers, the startup
  /// health probe and the history backup entry.
  final AppDatabase Function() createDatabase;

  final Future<DatabaseBootstrap> Function() ensureDatabaseReady;

  final Future<DatabaseHealth> Function(AppDatabase database)
  verifyDatabaseHealth;
}

/// Logging bootstrap and flush.
@immutable
class AppLoggingBootstrap {
  const new({
    this.bootstrapLogging = bootstrapLoggingAfterFirstFrame,
    this.flushLogs = _flushLogs,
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

/// Default health probe; the field name shadows the platform function, so the
/// constructor default goes through this alias.
Future<DatabaseHealth> _verifyDatabaseHealth(AppDatabase database) =>
    verifyDatabaseHealth(database);

/// Default database bootstrap; same shadowing rule as [_verifyDatabaseHealth].
Future<DatabaseBootstrap> _ensureDatabaseReady() => ensureDatabaseReady();

/// Default log flush; same shadowing rule as [_verifyDatabaseHealth].
Future<void> _flushLogs() => flushLogs();

DxccManager _createDxccManager(AppDatabase database) =>
    DxccManager(database: database);
