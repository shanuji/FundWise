import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/trade_performance_engine.dart';

void main() {
  test('FIFO realised P&L uses buy and sell charges', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 10, 'price': 100.0, 'charges': 10.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 4, 'price': 120.0, 'charges': 4.0, 'executed_at': '2026-02-01T10:00:00.000Z'},
      ],
      endingMarketValue: 600,
      valuationDate: DateTime.utc(2026, 3, 1),
    );
    expect(result.realisedPnl, closeTo(72, 0.0001));
    expect(result.xirrPercent, isNotNull);
  });

  test('same-time fills follow padded broker row order for FIFO', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'id': 'HIST-A-00000002', 'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 1, 'price': 130.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'id': 'HIST-A-00000001', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 1, 'price': 120.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'id': 'HIST-A-00000000', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 1, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
      ],
      endingMarketValue: 0,
    );
    expect(result.realisedPnl, closeTo(30, 0.0001));
  });

  test('internal transfer preserves FIFO lots and creates no realised P&L', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'id': 'buy-a', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 5, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'id': 'buy-b', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 5, 'price': 120.0, 'charges': 0.0, 'executed_at': '2026-01-02T10:00:00.000Z'},
        {'id': 'MOVE-1-OUT', 'side': 'TRANSFER_OUT', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 6, 'price': 110.0, 'charges': 0.0, 'executed_at': '2026-01-03T10:00:00.000Z'},
        {'id': 'MOVE-1-IN', 'side': 'TRANSFER_IN', 'basket_id': 'B', 'symbol': 'ABC', 'quantity': 6, 'price': 110.0, 'charges': 0.0, 'executed_at': '2026-01-03T10:00:00.000Z'},
        {'id': 'sell-b', 'side': 'SELL', 'basket_id': 'B', 'symbol': 'ABC', 'quantity': 2, 'price': 130.0, 'charges': 0.0, 'executed_at': '2026-01-04T10:00:00.000Z'},
      ],
      endingMarketValue: 800,
      valuationDate: DateTime.utc(2026, 2, 1),
    );
    // The transferred basket receives five shares at 100 and one at 120.
    expect(result.realisedPnl, closeTo(60, 0.0001));
  });


  test('keeps identical NSE and BSE symbols in separate FIFO books', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'exchange': 'NSE', 'quantity': 10, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'exchange': 'BSE', 'quantity': 4, 'price': 200.0, 'charges': 0.0, 'executed_at': '2026-01-02T10:00:00.000Z'},
        {'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'exchange': 'NSE', 'quantity': 5, 'price': 110.0, 'charges': 0.0, 'executed_at': '2026-01-03T10:00:00.000Z'},
        {'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'exchange': 'BSE', 'quantity': 2, 'price': 220.0, 'charges': 0.0, 'executed_at': '2026-01-04T10:00:00.000Z'},
      ],
      endingMarketValue: 0,
    );
    expect(result.realisedPnl, closeTo(90, 0.0001));
  });


  test('internal basket transfers do not change portfolio XIRR', () {
    final valuationDate = DateTime.utc(2026, 2, 1);
    final withoutTransfer = TradePerformanceEngine.calculate(
      transactions: [
        {'id': 'buy', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 10, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'id': 'sell', 'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 2, 'price': 130.0, 'charges': 0.0, 'executed_at': '2026-01-04T10:00:00.000Z'},
      ],
      endingMarketValue: 960,
      valuationDate: valuationDate,
    );
    final withTransfer = TradePerformanceEngine.calculate(
      transactions: [
        {'id': 'buy', 'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 10, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'id': 'MOVE-1-OUT', 'side': 'TRANSFER_OUT', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 6, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-03T10:00:00.000Z'},
        {'id': 'MOVE-1-IN', 'side': 'TRANSFER_IN', 'basket_id': 'B', 'symbol': 'ABC', 'quantity': 6, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-03T10:00:00.000Z'},
        {'id': 'sell', 'side': 'SELL', 'basket_id': 'B', 'symbol': 'ABC', 'quantity': 2, 'price': 130.0, 'charges': 0.0, 'executed_at': '2026-01-04T10:00:00.000Z'},
      ],
      endingMarketValue: 960,
      valuationDate: valuationDate,
    );

    expect(withTransfer.realisedPnl, closeTo(withoutTransfer.realisedPnl, 0.0001));
    expect(withTransfer.xirrPercent, isNotNull);
    expect(withoutTransfer.xirrPercent, isNotNull);
    expect(withTransfer.xirrPercent, closeTo(withoutTransfer.xirrPercent!, 0.0001));
  });

  test('withholds XIRR when ending market value is unavailable', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'side': 'BUY', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 10, 'price': 100.0, 'charges': 0.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'side': 'SELL', 'basket_id': 'A', 'symbol': 'ABC', 'quantity': 2, 'price': 120.0, 'charges': 0.0, 'executed_at': '2026-02-01T10:00:00.000Z'},
      ],
      endingMarketValue: null,
      valuationDate: DateTime.utc(2026, 3, 1),
    );

    expect(result.realisedPnl, closeTo(40, 0.0001));
    expect(result.xirrPercent, isNull);
  });

  test('XIRR is absent when no dated positive and negative flows exist', () {
    final result = TradePerformanceEngine.calculate(
      transactions: const [],
      endingMarketValue: 0,
      valuationDate: DateTime.utc(2026, 3, 1),
    );
    expect(result.xirrPercent, isNull);
    expect(result.realisedPnl, 0);
  });
}
