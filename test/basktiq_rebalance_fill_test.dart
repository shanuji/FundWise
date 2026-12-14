import 'package:basktiq/data/basktiq_ledger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final ledger = BasktIqLedger.instance;
  final now = DateTime.utc(2026, 12, 14);

  setUp(() async {
    await ledger.close();
    final path = await getDatabasesPath();
    await databaseFactory.deleteDatabase('$path/basktiq_ledger.db');
  });

  tearDown(() async {
    await ledger.close();
  });

  test('partial fill, duplicate reference and cancellation preserve actual execution',
      () async {
    await ledger.createBasket(
      id: 'B1',
      name: 'Core basket',
      targetsAreValid: false,
    );
    await ledger.recordOpeningHolding(
      basketId: 'B1',
      symbol: 'RELIANCE',
      exchange: 'NSE',
      companyName: 'Reliance Industries',
      quantity: 10,
      averageCost: 100,
      acquiredAt: now,
    );
    await ledger.saveRebalanceProposal(
      planId: 'P1',
      basketId: 'B1',
      mode: 'full',
      startingHoldingsValue: 1000,
      additionalCash: 0,
      sellProceeds: 0,
      buyValue: 200,
      cashRemaining: 0,
      createdAt: now,
      lines: [
        {
          'symbol': 'RELIANCE',
          'exchange': 'NSE',
          'company_name': 'Reliance Industries',
          'target_weight': 100.0,
          'reference_price': 100.0,
          'current_quantity': 10,
          'target_value': 1200.0,
          'proposed_buy': 2,
          'proposed_sell': 0,
          'projected_quantity': 12,
          'projected_value': 1200.0,
        },
      ],
    );

    final firstFill = {
      'transactionId': 'FILL-1',
      'sourceTradeId': 'BROKER-TRADE-1',
      'planId': 'P1',
      'symbol': 'RELIANCE',
      'exchange': 'NSE',
      'side': 'BUY',
      'quantity': 1,
      'price': 101.0,
      'charges': 1.0,
      'executedAt': now,
    };

    expect(
      await ledger.recordRebalanceFill(
        transactionId: firstFill['transactionId'] as String,
        sourceTradeId: firstFill['sourceTradeId'] as String,
        planId: firstFill['planId'] as String,
        symbol: firstFill['symbol'] as String,
        exchange: firstFill['exchange'] as String,
        side: firstFill['side'] as String,
        quantity: firstFill['quantity'] as int,
        price: firstFill['price'] as double,
        charges: firstFill['charges'] as double,
        executedAt: firstFill['executedAt'] as DateTime,
      ),
      isTrue,
    );

    expect(
      await ledger.recordRebalanceFill(
        transactionId: firstFill['transactionId'] as String,
        sourceTradeId: firstFill['sourceTradeId'] as String,
        planId: firstFill['planId'] as String,
        symbol: firstFill['symbol'] as String,
        exchange: firstFill['exchange'] as String,
        side: firstFill['side'] as String,
        quantity: firstFill['quantity'] as int,
        price: firstFill['price'] as double,
        charges: firstFill['charges'] as double,
        executedAt: firstFill['executedAt'] as DateTime,
      ),
      isFalse,
    );

    await expectLater(
      ledger.recordRebalanceFill(
        transactionId: 'FILL-OVER',
        sourceTradeId: 'BROKER-TRADE-OVER',
        planId: 'P1',
        symbol: 'RELIANCE',
        exchange: 'NSE',
        side: 'BUY',
        quantity: 2,
        price: 101,
        charges: 0,
        executedAt: now,
      ),
      throwsA(isA<StateError>()),
    );

    expect(await ledger.cancelRebalancePlan('P1'), isTrue);
    expect(await ledger.cancelRebalancePlan('P1'), isFalse);

    final plans = await ledger.rebalancePlans('B1');
    final holdings = await ledger.basketHoldings('B1');
    final fills = await ledger.rebalancePlanFills('P1');
    final transactions = await ledger.basketTransactions('B1');
    final wallet = await ledger.sharedWalletBalance();

    expect(plans.single['status'], 'CANCELLED');
    expect(holdings.single['quantity'], 11);
    expect(fills, hasLength(1));
    expect(transactions.where((row) => row['source'] == 'REBALANCE_FILL'),
        hasLength(1));
    expect(wallet, -102.0);
  });
}
