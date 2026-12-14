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
  test('duplicate broker reference is idempotent only when trade details match', () async {
    await ledger.createBasket(
      id: 'IDEMPOTENT',
      name: 'Idempotency basket',
      targetsAreValid: false,
    );

    Future<bool> importTrade({
      required String transactionId,
      int quantity = 3,
    }) {
      return ledger.importHistoricalTrade(
        transactionId: transactionId,
        sourceTradeId: 'BROKER-REF-IDEMPOTENT',
        basketId: 'IDEMPOTENT',
        symbol: 'TCS',
        exchange: 'NSE',
        side: 'BUY',
        quantity: quantity,
        price: 3500,
        charges: 2.5,
        executedAt: now,
        companyName: 'Tata Consultancy Services',
      );
    }

    expect(await importTrade(transactionId: 'LOCAL-1'), isTrue);
    // A second upload of the same broker row is a no-op, even if the
    // importer generated a different local transaction ID.
    expect(await importTrade(transactionId: 'LOCAL-2'), isFalse);
    await expectLater(
      importTrade(transactionId: 'LOCAL-3', quantity: 4),
      throwsA(isA<StateError>()),
    );

    final holdings = await ledger.basketHoldings('IDEMPOTENT');
    final transactions = await ledger.basketTransactions('IDEMPOTENT');
    expect(holdings.single['quantity'], 3);
    expect(transactions, hasLength(1));
    expect(transactions.single['id'], 'LOCAL-1');
  });

  test('daily contract-note import appends atomically and is idempotent', () async {
    await ledger.createBasket(
      id: 'PDF-DAY',
      name: 'Daily PDF basket',
      targetsAreValid: false,
    );
    await ledger.recordOpeningHolding(
      basketId: 'PDF-DAY',
      symbol: 'ABC',
      exchange: 'NSE',
      companyName: 'ABC Limited',
      quantity: 5,
      averageCost: 100,
      acquiredAt: now.subtract(const Duration(days: 1)),
    );

    final dailyTrades = <Map<String, Object?>>[
      {
        'transaction_id': 'PDF-LOCAL-1',
        'source_trade_id': 'ZERODHA-PDF-SELL-1',
        'symbol': 'ABC',
        'exchange': 'NSE',
        'side': 'SELL',
        'quantity': 2,
        'price': 110.0,
        'charges': 1.0,
        'executed_at': now,
      },
      {
        'transaction_id': 'PDF-LOCAL-2',
        'source_trade_id': 'ZERODHA-PDF-BUY-1',
        'symbol': 'ABC',
        'exchange': 'NSE',
        'side': 'BUY',
        'quantity': 3,
        'price': 120.0,
        'charges': 1.0,
        'executed_at': now.add(const Duration(seconds: 1)),
      },
    ];

    expect(
      await ledger.importHistoricalTrades(
        basketId: 'PDF-DAY',
        trades: dailyTrades,
      ),
      2,
    );
    final holding = (await ledger.basketHoldings('PDF-DAY')).single;
    expect(holding['quantity'], 6);
    expect(
      (holding['average_cost'] as num).toDouble(),
      closeTo((300 + 361) / 6, 0.0001),
    );

    final repeated = dailyTrades.asMap().entries.map((entry) => {
      ...entry.value,
      'transaction_id': 'PDF-REPEAT-${entry.key}',
    }).toList();
    expect(
      await ledger.importHistoricalTrades(
        basketId: 'PDF-DAY',
        trades: repeated,
      ),
      0,
    );

    await expectLater(
      ledger.importHistoricalTrades(
        basketId: 'PDF-DAY',
        trades: [
          {...dailyTrades.first, 'quantity': 3},
        ],
      ),
      throwsA(isA<StateError>()),
    );

    final beforeFailedBatch = await ledger.basketTransactions('PDF-DAY');
    await expectLater(
      ledger.importHistoricalTrades(
        basketId: 'PDF-DAY',
        trades: [
          {
            'transaction_id': 'PDF-ROLLBACK-BUY',
            'source_trade_id': 'ZERODHA-PDF-ROLLBACK-BUY',
            'symbol': 'XYZ',
            'exchange': 'NSE',
            'side': 'BUY',
            'quantity': 1,
            'price': 50.0,
            'charges': 0.0,
            'executed_at': now,
          },
          {
            'transaction_id': 'PDF-ROLLBACK-SELL',
            'source_trade_id': 'ZERODHA-PDF-ROLLBACK-SELL',
            'symbol': 'ABC',
            'exchange': 'NSE',
            'side': 'SELL',
            'quantity': 99,
            'price': 100.0,
            'charges': 0.0,
            'executed_at': now,
          },
        ],
      ),
      throwsA(isA<StateError>()),
    );
    expect(await ledger.basketHoldings('PDF-DAY'), hasLength(1));
    expect((await ledger.basketHoldings('PDF-DAY')).single['quantity'], 6);
    expect(await ledger.basketTransactions('PDF-DAY'), hasLength(beforeFailedBatch.length));
  });

  test('tradebook reconciliation mismatch rolls back without changing holdings', () async {
    await ledger.createBasket(
      id: 'B2',
      name: 'Reconciliation basket',
      targetsAreValid: false,
    );
    await ledger.recordOpeningHolding(
      basketId: 'B2',
      symbol: 'RELIANCE',
      exchange: 'NSE',
      companyName: 'Reliance Industries',
      quantity: 10,
      averageCost: 100,
      acquiredAt: now,
    );
    await ledger.saveRebalanceProposal(
      planId: 'P2',
      basketId: 'B2',
      mode: 'full',
      startingHoldingsValue: 1000,
      additionalCash: 0,
      sellProceeds: 0,
      buyValue: 100,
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
          'target_value': 1100.0,
          'proposed_buy': 1,
          'proposed_sell': 0,
          'projected_quantity': 11,
          'projected_value': 1100.0,
        },
      ],
    );
    await ledger.recordRebalanceFill(
      transactionId: 'FILL-2',
      sourceTradeId: 'BROKER-TRADE-2',
      planId: 'P2',
      symbol: 'RELIANCE',
      exchange: 'NSE',
      side: 'BUY',
      quantity: 1,
      price: 101,
      charges: 1,
      executedAt: now,
    );

    final matchingTrade = {
      'transaction_id': 'IMPORT-MATCH-2',
      'source_trade_id': 'LOCAL-IMPORT-REF-2',
      'broker_trade_id': 'BROKER-TRADE-2',
      'symbol': 'RELIANCE',
      'exchange': 'NSE',
      'side': 'BUY',
      'quantity': 1,
      'price': 101.0,
      'charges': 1.0,
      'executed_at': now,
    };
    final preview = await ledger.previewTradebookReconciliation(
      basketId: 'B2',
      trades: [matchingTrade],
    );
    expect(preview, {
      'tracked_fills': 1,
      'matched_fills': 1,
      'all_matched': true,
    });

    // Preview is strictly read-only: holdings, fills and ledger entries remain
    // untouched even when the uploaded tradebook is a valid match.
    expect((await ledger.basketHoldings('B2')).single['quantity'], 11);
    expect((await ledger.rebalancePlanFills('P2')).single['transaction_id'],
        'FILL-2');
    expect((await ledger.basketTransactions('B2'))
        .where((row) => row['id'] == 'FILL-2'), hasLength(1));

    await expectLater(
      ledger.previewTradebookReconciliation(
        basketId: 'B2',
        trades: [
          {...matchingTrade, 'broker_trade_id': 'WRONG-TRADE'},
        ],
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      ledger.replaceBasketFromTradebook(
        basketId: 'B2',
        trades: [
          {
            'transaction_id': 'IMPORT-2',
            'source_trade_id': 'OTHER-TRADE-2',
            'broker_trade_id': 'OTHER-TRADE-2',
            'symbol': 'RELIANCE',
            'exchange': 'NSE',
            'side': 'BUY',
            'quantity': 1,
            'price': 101.0,
            'charges': 1.0,
            'executed_at': now,
          },
        ],
        positions: [
          {
            'symbol': 'RELIANCE',
            'exchange': 'NSE',
            'quantity': 1,
            'average_cost': 102.0,
          },
        ],
      ),
      throwsA(isA<StateError>()),
    );

    final holdings = await ledger.basketHoldings('B2');
    final fills = await ledger.rebalancePlanFills('P2');
    final transactions = await ledger.basketTransactions('B2');
    expect(holdings.single['quantity'], 11);
    expect(fills.single['transaction_id'], 'FILL-2');
    expect(transactions.map((row) => row['id']), contains('FILL-2'));
  });

}
