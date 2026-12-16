import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/portfolio_valuation.dart';

void main() {
  group('PortfolioValuation', () {
    test('calculates market value and unrealised P&L for priced holdings', () {
      final result = PortfolioValuation.calculate(const [
        PortfolioValuationInput(symbol: 'INFY', quantity: 10, costValue: 14000, marketPrice: 1500),
        PortfolioValuationInput(symbol: 'TCS', quantity: 2, costValue: 7000, marketPrice: 3500),
      ]);
      expect(result.marketValue, 22000);
      expect(result.pricedCostValue, 21000);
      expect(result.unrealisedPnl, 1000);
      expect(result.pricedCount, 2);
      expect(result.unpricedCount, 0);
    });

    test('excludes missing or invalid quotes instead of treating them as zero', () {
      final result = PortfolioValuation.calculate(const [
        PortfolioValuationInput(symbol: 'INFY', quantity: 10, costValue: 14000, marketPrice: 1500),
        PortfolioValuationInput(symbol: 'TCS', quantity: 2, costValue: 7000, marketPrice: null),
        PortfolioValuationInput(symbol: 'BAD', quantity: 1, costValue: 100, marketPrice: 0),
      ]);
      expect(result.marketValue, 15000);
      expect(result.pricedCostValue, 14000);
      expect(result.unrealisedPnl, 1000);
      expect(result.pricedCount, 1);
      expect(result.unpricedCount, 2);
    });
  });
}
