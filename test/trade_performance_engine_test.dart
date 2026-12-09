import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/trade_performance_engine.dart';

void main() {
  test('FIFO realised P&L uses buy and sell charges', () {
    final result = TradePerformanceEngine.calculate(
      transactions: [
        {'side': 'BUY', 'symbol': 'ABC', 'quantity': 10, 'price': 100.0, 'charges': 10.0, 'executed_at': '2026-01-01T10:00:00.000Z'},
        {'side': 'SELL', 'symbol': 'ABC', 'quantity': 4, 'price': 120.0, 'charges': 4.0, 'executed_at': '2026-02-01T10:00:00.000Z'},
      ],
      endingMarketValue: 600,
      valuationDate: DateTime.utc(2026, 3, 1),
    );
    // Unit cost is 101; sale proceeds net of charges are 476.
    expect(result.realisedPnl, closeTo(72, 0.0001));
    expect(result.xirrPercent, isNotNull);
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
