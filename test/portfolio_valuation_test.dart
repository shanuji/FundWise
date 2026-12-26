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

    test('excludes invalid cost basis instead of contaminating P&L', () {
      final result = PortfolioValuation.calculate(const [
        PortfolioValuationInput(
          symbol: 'INFY',
          quantity: 10,
          costValue: double.nan,
          marketPrice: 1500,
        ),
        PortfolioValuationInput(
          symbol: 'TCS',
          quantity: 2,
          costValue: -7000,
          marketPrice: 3500,
        ),
        PortfolioValuationInput(
          symbol: 'HDFCBANK',
          quantity: 1,
          costValue: 1500,
          marketPrice: 1600,
        ),
      ]);
      expect(result.marketValue, 1600);
      expect(result.pricedCostValue, 1500);
      expect(result.unrealisedPnl, 100);
      expect(result.pricedCount, 1);
      expect(result.unpricedCount, 2);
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

  group('PortfolioBasketValuation', () {
    test('values allocated shares using average cost basis', () {
      final result = PortfolioBasketValuation.calculate(const [
        PortfolioBasketHoldingInput(allocatedQuantity: 4, averageCost: 100, marketPrice: 125),
        PortfolioBasketHoldingInput(allocatedQuantity: 2, averageCost: 50, marketPrice: 45),
      ]);
      expect(result.allocatedShares, 6);
      expect(result.pricedPositions, 2);
      expect(result.unpricedPositions, 0);
      expect(result.marketValue, 590);
      expect(result.pricedCostValue, 500);
      expect(result.unrealisedPnl, 90);
    });

    test('excludes invalid average cost from basket P&L', () {
      final result = PortfolioBasketValuation.calculate(const [
        PortfolioBasketHoldingInput(
          allocatedQuantity: 2,
          averageCost: double.infinity,
          marketPrice: 125,
        ),
        PortfolioBasketHoldingInput(
          allocatedQuantity: 3,
          averageCost: 50,
          marketPrice: 60,
        ),
      ]);
      expect(result.allocatedShares, 5);
      expect(result.pricedPositions, 1);
      expect(result.unpricedPositions, 1);
      expect(result.marketValue, 180);
      expect(result.pricedCostValue, 150);
      expect(result.unrealisedPnl, 30);
    });

    test('marks missing quotes as unpriced and excludes them from P&L', () {
      final result = PortfolioBasketValuation.calculate(const [
        PortfolioBasketHoldingInput(allocatedQuantity: 4, averageCost: 100, marketPrice: 125),
        PortfolioBasketHoldingInput(allocatedQuantity: 2, averageCost: 50, marketPrice: null),
      ]);
      expect(result.allocatedShares, 6);
      expect(result.pricedPositions, 1);
      expect(result.unpricedPositions, 1);
      expect(result.marketValue, 500);
      expect(result.pricedCostValue, 400);
      expect(result.unrealisedPnl, 100);
    });
  });
}
