import 'dart:typed_data';

import 'package:basktiq/data/basktiq_ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final ledger = BasktIqLedger.instance;

  setUp(() async {
    await ledger.close();
    final path = await getDatabasesPath();
    await databaseFactory.deleteDatabase('$path/basktiq_ledger.db');
  });

  tearDown(() async {
    await ledger.close();
  });

  test('schema version 4 upgrades by creating cash reservations', () async {
    final db = await ledger.database;
    await db.execute('DROP TABLE cash_reservations');
    await db.execute('PRAGMA user_version = 4');
    await ledger.close();

    final upgraded = await ledger.database;
    final tables = await upgraded.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      ['cash_reservations'],
    );
    final version = await upgraded.rawQuery('PRAGMA user_version');

    expect(tables, hasLength(1));
    expect((version.single.values.single as num).toInt(), 5);
  });

  test('invalid backup is rejected without replacing current data', () async {
    await ledger.createBasket(
      id: 'KEEP',
      name: 'Keep this basket',
      targetsAreValid: false,
    );

    await expectLater(
      ledger.restoreDatabaseBytes(Uint8List.fromList([1, 2, 3, 4, 5])),
      throwsA(anything),
    );

    final baskets = await ledger.listBaskets();
    expect(baskets.map((row) => row['id']), contains('KEEP'));
  });

  test('backup preview reports snapshot counts without changing live data', () async {
    await ledger.createBasket(id: 'SNAP', name: 'Snapshot', targetsAreValid: false);
    final snapshot = await ledger.exportDatabaseBytes();
    await ledger.createBasket(id: 'LIVE', name: 'Live only', targetsAreValid: false);
    final preview = await ledger.previewDatabaseBytes(snapshot);
    expect(preview['baskets'], 1);
    expect((await ledger.listBaskets()).map((row) => row['id']), contains('LIVE'));
  });
  test('restore replaces data only after validating a complete backup', () async {
    await ledger.createBasket(
      id: 'BACKUP',
      name: 'Snapshot basket',
      targetsAreValid: false,
    );
    final snapshot = await ledger.exportDatabaseBytes();

    await ledger.createBasket(
      id: 'LATER',
      name: 'Created after snapshot',
      targetsAreValid: false,
    );
    expect((await ledger.listBaskets()).map((row) => row['id']),
        containsAll(['BACKUP', 'LATER']));

    await ledger.restoreDatabaseBytes(snapshot);

    final restored = await ledger.listBaskets();
    expect(restored.map((row) => row['id']), contains('BACKUP'));
    expect(restored.map((row) => row['id']), isNot(contains('LATER')));
  });
}
