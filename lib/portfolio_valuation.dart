/// Pure portfolio valuation calculations. Missing quotes are excluded from
/// market value and unrealised P&L rather than being treated as zero.
class PortfolioValuationInput {
  final String symbol;
  final double quantity;
  final double costValue;
  final double? marketPrice;

  const PortfolioValuationInput({
    required this.symbol,
    required this.quantity,
    required this.costValue,
    required this.marketPrice,
  });
}

class PortfolioValuation {
  final double marketValue;
  final double pricedCostValue;
  final double unrealisedPnl;
  final int pricedCount;
  final int unpricedCount;

  const PortfolioValuation({
    required this.marketValue,
    required this.pricedCostValue,
    required this.unrealisedPnl,
    required this.pricedCount,
    required this.unpricedCount,
  });

  factory PortfolioValuation.calculate(List<PortfolioValuationInput> holdings) {
    var marketValue = 0.0;
    var pricedCostValue = 0.0;
    var pricedCount = 0;
    var unpricedCount = 0;
    for (final holding in holdings) {
      final price = holding.marketPrice;
      if (price == null ||
          !price.isFinite ||
          price <= 0 ||
          !holding.quantity.isFinite ||
          holding.quantity <= 0 ||
          !holding.costValue.isFinite ||
          holding.costValue < 0) {
        unpricedCount++;
        continue;
      }
      marketValue += holding.quantity * price;
      pricedCostValue += holding.costValue;
      pricedCount++;
    }
    return PortfolioValuation(
      marketValue: marketValue,
      pricedCostValue: pricedCostValue,
      unrealisedPnl: marketValue - pricedCostValue,
      pricedCount: pricedCount,
      unpricedCount: unpricedCount,
    );
  }
}

class PortfolioBasketHoldingInput {
  final int allocatedQuantity;
  final double averageCost;
  final double? marketPrice;

  const PortfolioBasketHoldingInput({
    required this.allocatedQuantity,
    required this.averageCost,
    required this.marketPrice,
  });
}

class PortfolioBasketValuation {
  final int allocatedShares;
  final int pricedPositions;
  final int unpricedPositions;
  final double marketValue;
  final double pricedCostValue;
  final double unrealisedPnl;

  const PortfolioBasketValuation({
    required this.allocatedShares,
    required this.pricedPositions,
    required this.unpricedPositions,
    required this.marketValue,
    required this.pricedCostValue,
    required this.unrealisedPnl,
  });

  factory PortfolioBasketValuation.calculate(
    List<PortfolioBasketHoldingInput> holdings,
  ) {
    var allocatedShares = 0;
    var pricedPositions = 0;
    var unpricedPositions = 0;
    var marketValue = 0.0;
    var pricedCostValue = 0.0;
    for (final holding in holdings) {
      if (holding.allocatedQuantity <= 0) continue;
      allocatedShares += holding.allocatedQuantity;
      final price = holding.marketPrice;
      if (price == null ||
          !price.isFinite ||
          price <= 0 ||
          !holding.averageCost.isFinite ||
          holding.averageCost < 0) {
        unpricedPositions++;
        continue;
      }
      marketValue += holding.allocatedQuantity * price;
      pricedCostValue += holding.allocatedQuantity * holding.averageCost;
      pricedPositions++;
    }
    return PortfolioBasketValuation(
      allocatedShares: allocatedShares,
      pricedPositions: pricedPositions,
      unpricedPositions: unpricedPositions,
      marketValue: marketValue,
      pricedCostValue: pricedCostValue,
      unrealisedPnl: marketValue - pricedCostValue,
    );
  }
}
