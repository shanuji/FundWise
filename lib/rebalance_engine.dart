import 'basket_models.dart';

enum RebalanceMode { full, buyOnly }

class RebalanceLine {
  final BasketConstituent constituent;
  final int currentQuantity;
  final double targetValue;
  final int proposedBuy;
  final int proposedSell;
  final int projectedQuantity;
  final double projectedValue;

  const RebalanceLine({
    required this.constituent,
    required this.currentQuantity,
    required this.targetValue,
    required this.proposedBuy,
    required this.proposedSell,
    required this.projectedQuantity,
    required this.projectedValue,
  });

  double get deviation => projectedValue - targetValue;
}

class RebalancePlan {
  final RebalanceMode mode;
  final double startingHoldingsValue;
  final double additionalCash;
  final double sellProceeds;
  final double buyValue;
  final double cashRemaining;
  final List<RebalanceLine> lines;

  const RebalancePlan({
    required this.mode,
    required this.startingHoldingsValue,
    required this.additionalCash,
    required this.sellProceeds,
    required this.buyValue,
    required this.cashRemaining,
    required this.lines,
  });

  double get projectedPortfolioValue =>
      lines.fold<double>(0, (sum, line) => sum + line.projectedValue) +
      cashRemaining;
}

/// Produces a proposal only. It never places orders or changes the ledger.
class RebalanceEngine {
  const RebalanceEngine();

  RebalancePlan calculate({
    required List<BasketConstituent> targets,
    required Map<String, int> currentQuantities,
    required Map<String, double> prices,
    required double additionalCash,
    required RebalanceMode mode,
  }) {
    if (targets.isEmpty) throw ArgumentError('At least one target is required.');
    if (!additionalCash.isFinite || additionalCash < 0) {
      throw ArgumentError('Additional cash cannot be negative.');
    }
    final totalWeight =
        targets.fold<double>(0, (sum, item) => sum + item.targetWeight);
    if ((totalWeight - 100).abs() > 0.05 ||
        targets.any((item) =>
            !item.targetWeight.isFinite ||
            item.targetWeight <= 0 ||
            item.targetWeight > 100)) {
      throw ArgumentError('Target weights must total 100%.');
    }

    final seen = <String>{};
    var holdingsValue = 0.0;
    final quantities = <String, int>{};
    final priceBySymbol = <String, double>{};

    // Include every current holding, even if it has since been removed from
    // the target. Full rebalance can sell it; buy-only keeps it visible as drift.
    for (final entry in currentQuantities.entries) {
      final symbol = entry.key.trim().toUpperCase();
      final price = prices[symbol];
      if (symbol.isEmpty || entry.value < 0 ||
          price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('Invalid price or holding for $symbol.');
      }
      quantities[symbol] = entry.value;
      priceBySymbol[symbol] = price;
      holdingsValue += entry.value * price;
    }

    for (final item in targets) {
      final symbol = item.symbol.trim().toUpperCase();
      final price = prices[symbol];
      if (symbol.isEmpty || !seen.add(symbol)) {
        throw ArgumentError('Target symbols must be unique and non-empty.');
      }
      if (price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('A valid price is required for $symbol.');
      }
      quantities.putIfAbsent(symbol, () => 0);
      priceBySymbol[symbol] = price;
    }

    final targetPortfolioValue = holdingsValue + additionalCash;
    if (targetPortfolioValue <= 0 || !targetPortfolioValue.isFinite) {
      throw ArgumentError('Existing holdings or additional cash are required.');
    }
    final targetValues = <String, double>{
      for (final item in targets)
        item.symbol.trim().toUpperCase():
            targetPortfolioValue * item.targetWeight / totalWeight,
    };

    var sellProceeds = 0.0;
    final sellQuantities = <String, int>{};
    if (mode == RebalanceMode.full) {
      for (final entry in quantities.entries.toList()) {
        final symbol = entry.key;
        final targetValue = targetValues[symbol] ?? 0;
        final targetQty = (targetValue / priceBySymbol[symbol]!).floor();
        final sellQty = (entry.value - targetQty).clamp(0, entry.value);
        if (sellQty > 0) {
          sellQuantities[symbol] = sellQty;
          quantities[symbol] = entry.value - sellQty;
          sellProceeds += sellQty * priceBySymbol[symbol]!;
        }
      }
    }

    final cashAvailable = additionalCash + sellProceeds;
    var cash = cashAvailable;
    var buyValue = 0.0;

    double objective({String? incrementSymbol, double? remainingCash}) {
      final cashValue = remainingCash ?? cash;
      final normalizedCash = cashValue / targetPortfolioValue;
      var error = normalizedCash * normalizedCash;
      for (final entry in quantities.entries) {
        final symbol = entry.key;
        final quantity = entry.value +
            (symbol == incrementSymbol ? 1 : 0);
        final delta =
            quantity * priceBySymbol[symbol]! - (targetValues[symbol] ?? 0);
        final normalized = delta / targetPortfolioValue;
        error += normalized * normalized;
      }
      return error;
    }

    var currentError = objective();
    var iterations = 0;
    while (iterations < 100000) {
      String? bestSymbol;
      var bestError = currentError;
      for (final item in targets) {
        final symbol = item.symbol.toUpperCase();
        final price = priceBySymbol[symbol]!;
        if (price > cash + 0.000001) continue;
        final candidate = objective(
          incrementSymbol: symbol,
          remainingCash: cash - price,
        );
        if (candidate < bestError - 1e-12) {
          bestError = candidate;
          bestSymbol = symbol;
        }
      }
      if (bestSymbol == null) break;
      final price = priceBySymbol[bestSymbol]!;
      quantities[bestSymbol] = quantities[bestSymbol]! + 1;
      cash -= price;
      buyValue += price;
      currentError = bestError;
      iterations++;
    }

    final lines = targets.map((item) {
      final symbol = item.symbol.toUpperCase();
      final current = currentQuantities[symbol] ?? 0;
      final sell = sellQuantities[symbol] ?? 0;
      final projected = quantities[symbol]!;
      final bought = projected - (current - sell);
      return RebalanceLine(
        constituent: item,
        currentQuantity: current,
        targetValue: targetValues[symbol]!,
        proposedBuy: bought,
        proposedSell: sell,
        projectedQuantity: projected,
        projectedValue: projected * priceBySymbol[symbol]!,
      );
    }).toList();

    // Keep removed constituents visible in the proposal. In full mode these
    // appear as explicit liquidation rows; in buy-only mode they remain as
    // off-target holdings rather than disappearing from the preview.
    for (final entry in currentQuantities.entries) {
      final symbol = entry.key.trim().toUpperCase();
      if (seen.contains(symbol)) continue;
      final sell = sellQuantities[symbol] ?? 0;
      final projected = quantities[symbol]!;
      lines.add(RebalanceLine(
        constituent: BasketConstituent(
          symbol: symbol,
          name: symbol,
          targetWeight: 0,
        ),
        currentQuantity: entry.value,
        targetValue: 0,
        proposedBuy: 0,
        proposedSell: sell,
        projectedQuantity: projected,
        projectedValue: projected * priceBySymbol[symbol]!,
      ));
    }

    return RebalancePlan(
      mode: mode,
      startingHoldingsValue: holdingsValue,
      additionalCash: additionalCash,
      sellProceeds: sellProceeds,
      buyValue: buyValue,
      cashRemaining: cash < 0.005 ? 0 : cash,
      lines: lines,
    );
  }
}
