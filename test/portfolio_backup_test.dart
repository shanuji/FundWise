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
  });

  test('restore replaces all three data groups', () async {
    final prefs = await SharedPreferences.getInstance();
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': 'basktiq-backup',
      'schemaVersion': PortfolioBackup.schemaVersion,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'data': {
        PortfolioBackup.basketKey: jsonEncode([
          {'id': 'b2', 'name': 'Satellite'}
        ]),
        PortfolioBackup.holdingsKey: '[]',
        PortfolioBackup.allocationKey: '{}',
      }
    })));

    await PortfolioBackup.restore(bytes);

    expect(jsonDecode(prefs.getString(PortfolioBackup.basketKey)!).single['id'], 'b2');
    expect(jsonDecode(prefs.getString(PortfolioBackup.holdingsKey)!), isEmpty);
    expect(jsonDecode(prefs.getString(PortfolioBackup.allocationKey)!), isEmpty);
  });

  test('invalid backup is rejected without modifying saved data', () async {
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString(PortfolioBackup.basketKey);
    final bytes = Uint8List.fromList(utf8.encode('{"format":"not-basktiq"}'));

    await expectLater(PortfolioBackup.restore(bytes), throwsFormatException);
    expect(prefs.getString(PortfolioBackup.basketKey), original);
  });
}
