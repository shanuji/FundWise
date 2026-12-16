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
      if (price == null || !price.isFinite || price <= 0 ||
          !holding.quantity.isFinite || holding.quantity <= 0) {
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
