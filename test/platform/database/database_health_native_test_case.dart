import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/platform/database/database_health_native.dart';

void main() {
  test('reports a healthy native file database', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final health = await verifyDatabaseHealth(database);

    expect(health.ok, isTrue);
    expect(health.error, isNull);
    expect(health.implementation, 'native-file');
    expect(health.persistent, isTrue);
  });

  test('reports a non-persistent failure for a closed database', () async {
    final database = AppDatabase(NativeDatabase.memory());
    // The connection opens lazily, so touch the schema before closing it.
    await database.customSelect('SELECT 1').getSingle();
    await database.close();

    final health = await verifyDatabaseHealth(database);

    expect(health.ok, isFalse);
    expect(health.error, isNotNull);
    expect(health.error, isNotEmpty);
    expect(health.persistent, isFalse);
    expect(health.implementation, isEmpty);
  });
}
