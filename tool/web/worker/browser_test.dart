import 'dart:js_interop';

import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

@JS('console.log')
external void _report(String message);

class _User implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

Future<void> main() async {
  final args = Uri.base.queryParameters;
  for (final seed in [args.containsKey('seed'), false]) {
    final result = await WasmDatabase.open(
      databaseName: 'worker_regression',
      sqlite3Uri: Uri.parse(args['wasm']!),
      driftWorkerUri: Uri.parse(args['worker']!),
    );
    final db = result.resolvedExecutor;
    try {
      if (result.chosenImplementation == WasmStorageImplementation.inMemory) {
        throw StateError('Unexpected memory fallback');
      }
      await db.ensureOpen(_User());
      if (seed) {
        await db.runCustom('CREATE TABLE records (v INTEGER UNIQUE)');
        await db.runCustom('INSERT INTO records VALUES (42)');
      }
      final rows = await db.runSelect('SELECT v FROM records', []);
      if (rows.single['v'] != 42) throw StateError('Lost record');
      try {
        await db.runCustom('INSERT INTO records VALUES (42)');
      } catch (error) {
        if (!error.toString().contains('UNIQUE')) rethrow;
        _report('persisted ${result.chosenImplementation.name}');
        continue;
      }
      throw StateError('Missing constraint error');
    } finally {
      await db.close();
    }
  }
  _report('database passed');
}
