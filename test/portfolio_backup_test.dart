import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basktiq/portfolio_backup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      PortfolioBackup.basketKey: jsonEncode([
        {'id': 'b1', 'name': 'Core basket'}
      ]),
      PortfolioBackup.holdingsKey: jsonEncode([
        {
          'symbol': 'INFY',
          'isin': 'INE009A01021',
          'quantity': 10,
          'averageCost': 1200.0,
          'costValue': 12000.0,
          'realisedPnl': 500.0,
        }
      ]),
      PortfolioBackup.allocationKey: jsonEncode({
        'INFY': {'b1': 6}
      }),
      PortfolioBackup.manualPricesKey: jsonEncode({'INFY': 1550.0}),
    });
  });

  test('backup captures saved baskets, holdings and allocations', () async {
    final bytes = await PortfolioBackup.create();
    final decoded = jsonDecode(utf8.decode(bytes)) as Map;
    expect(decoded['format'], 'basktiq-backup');
    expect(decoded['schemaVersion'], PortfolioBackup.schemaVersion);
    final data = decoded['data'] as Map;
    expect(jsonDecode(data[PortfolioBackup.basketKey] as String), hasLength(1));
    expect(jsonDecode(data[PortfolioBackup.holdingsKey] as String), hasLength(1));
    expect(jsonDecode(data[PortfolioBackup.allocationKey] as String)['INFY']['b1'], 6);
    expect(jsonDecode(data[PortfolioBackup.manualPricesKey] as String)['INFY'], 1550.0);
  });

  test('restore replaces all three data groups', () async {
    final prefs = await SharedPreferences.getInstance();
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b2', 'name': 'Satellite', 'lines': [{'symbol': 'TCS', 'name': 'TCS', 'weight': 100.0, 'price': 3400.0}]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: jsonEncode({'TCS': 3400.0}),
      }
    })));

    await PortfolioBackup.restore(bytes);

    expect(jsonDecode(prefs.getString(PortfolioBackup.basketKey)!).single['id'], 'b2');
    expect(jsonDecode(prefs.getString(PortfolioBackup.holdingsKey)!), isEmpty);
    expect(jsonDecode(prefs.getString(PortfolioBackup.allocationKey)!), isEmpty);
    expect(jsonDecode(prefs.getString(PortfolioBackup.manualPricesKey)!)['TCS'], 3400.0);
  });

  test('restores legacy version 1 backups without manual price overrides', () async {
    final prefs = await SharedPreferences.getInstance();
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.legacySchemaVersion,
      'data': {
        PortfolioBackup.basketKey: '[]',
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
      }
    })));

    await PortfolioBackup.restore(bytes);

    expect(jsonDecode(prefs.getString(PortfolioBackup.manualPricesKey)!), isEmpty);
  });

  test('rejects invalid manual quote in backup before writing anything', () async {
    final prefs = await SharedPreferences.getInstance();
    final originalBaskets = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: '[]',
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: jsonEncode({'INFY': -1}),
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.basketKey), originalBaskets);
  });

  test('invalid backup is rejected without modifying saved data', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode('{"format":"not-basktiq"}'));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.basketKey), original);
  });

  test('accepts empty baskets for later portfolio allocation', () async {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b1', 'name': 'Tradebook allocation basket', 'lines': []}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    final validated = PortfolioBackup.validate(bytes);
    expect(jsonDecode(validated[PortfolioBackup.basketKey]!).single['lines'], isEmpty);
  });

  test('accepts partial baskets with unresolved ticker and zero price', () async {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b1', 'name': 'Draft', 'lines': [
            {'symbol': '', 'name': 'OCR company name', 'weight': 0, 'price': 0}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    expect(PortfolioBackup.validate(bytes), contains(PortfolioBackup.basketKey));
  });

  test('rejects malformed nested basket rows before changing preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {
            'id': 'b1',
            'name': 'Broken basket',
            'lines': [
              {'symbol': 'INFY', 'name': 'Infosys', 'weight': 101, 'price': 1500}
            ],
          }
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.basketKey), original);
  });

  test('rejects fractional basket allocations during restore', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b1', 'name': 'Core', 'lines': [
            {'symbol': 'INFY', 'name': 'Infosys', 'weight': 100, 'price': 1500}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: jsonEncode({
          'INFY': {'b1': 1.5}
        }),
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.basketKey), original);
  });
  test('rejects duplicate holding symbols ignoring case before writing', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.holdingsKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: '[]',
        PortfolioBackup.holdingsKey: jsonEncode([
          {'symbol': 'INFY', 'quantity': 1, 'averageCost': 10, 'costValue': 10, 'realisedPnl': 0},
          {'symbol': 'infy', 'quantity': 2, 'averageCost': 11, 'costValue': 22, 'realisedPnl': 0},
        ]),
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.holdingsKey), original);
  });

  test('rejects manual price symbols duplicated after normalization', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.manualPricesKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: '[]',
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: jsonEncode({'INFY': 1500, 'infy': 1510}),
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.manualPricesKey), original);
  });

  test('rejects allocations that reference a deleted or unknown basket', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.allocationKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b1', 'name': 'Core', 'lines': [
            {'symbol': 'INFY', 'name': 'Infosys', 'weight': 100, 'price': 1500}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: jsonEncode({'INFY': {'deleted-basket': 2}}),
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.allocationKey), original);
  });

  test('rejects allocation symbols duplicated after normalization', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.allocationKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b1', 'name': 'Core', 'lines': [
            {'symbol': 'INFY', 'name': 'Infosys', 'weight': 100, 'price': 1500}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: jsonEncode({
          'INFY': {'b1': 2},
          'infy': {'b1': 3},
        }),
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.allocationKey), original);
  });

  test('validate accepts a valid backup without changing preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    final originalBaskets = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b2', 'name': 'Satellite', 'lines': [
            {'symbol': 'TCS', 'name': 'TCS', 'weight': 100.0, 'price': 3400.0}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    final validated = PortfolioBackup.validate(bytes);

    expect(jsonDecode(validated[PortfolioBackup.basketKey]!).single['id'], 'b2');
    expect(prefs.getString(PortfolioBackup.basketKey), originalBaskets);
  });

  test('validate rejects malformed nested data before confirmation', () async {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b2', 'name': 'Broken', 'lines': [
            {'symbol': 'TCS', 'name': 'TCS', 'weight': -1.0, 'price': 3400.0}
          ]}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
        PortfolioBackup.manualPricesKey: '{}',
      }
    })));

    expect(() => PortfolioBackup.validate(bytes), throwsFormatException);
  });

}
