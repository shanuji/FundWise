import 'basket_models.dart';

/// Whole-share basket allocator.
///
/// It greedily builds a budget-safe allocation, then improves it with
/// one-for-one share exchanges. The squared-error objective includes unspent
/// cash as an allocation bucket. This is a deterministic local-search
/// heuristic, not a proof of the globally optimal integer allocation.
class BasketOptimizer {
  const BasketOptimizer();

  BasketAllocation calculate({
    required double budget,
    required List<BasketConstituent> constituents,
    required Map<String, double> prices,
  }) {
    if (!budget.isFinite || budget <= 0) {
      throw ArgumentError.value(budget, 'budget', 'Must be positive.');
    }
    if (constituents.isEmpty) {
      throw ArgumentError('At least one constituent is required.');
    }

    final totalWeight = constituents.fold<double>(
      0,
      (sum, item) => sum + item.targetWeight,
    );
    if (constituents.any((item) =>
            !item.targetWeight.isFinite || item.targetWeight <= 0) ||
        (totalWeight - 100).abs() > 0.05) {
      throw ArgumentError('Target weights must be positive and total 100%.');
    }

    final symbols = <String>{};
    final normalizedPrices = <String, double>{};
    for (final entry in prices.entries) {
      final key = entry.key.trim().toUpperCase();
      if (key.isNotEmpty) normalizedPrices[key] = entry.value;
    }
    for (final item in constituents) {
      final symbol = item.symbol.trim().toUpperCase();
      if (symbol.isEmpty || !symbols.add(symbol)) {
        throw ArgumentError('Stock symbols must be non-empty and unique.');
      }
      final price = normalizedPrices[symbol];
      if (price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('A valid price is required for $symbol.');
      }
    }

    final targetValues = constituents
        .map((item) => budget * item.targetWeight / totalWeight)
        .toList();

    // Start at each constituent's whole-share target allocation. Flooring
    // every target value guarantees this seed cannot exceed the budget and
    // avoids the old zero-to-budget greedy walk, which could stop at a poor
    // local solution simply because the first share of an expensive stock
    // increased the cash-bucket error.
    final quantities = List<int>.generate(
      constituents.length,
      (index) => (targetValues[index] /
              normalizedPrices[constituents[index].symbol.trim().toUpperCase()]!)
          .floor(),
    );
    var deployed = 0.0;
    for (var i = 0; i < constituents.length; i++) {
      deployed += quantities[i] *
          normalizedPrices[constituents[i].symbol.trim().toUpperCase()]!;
    }
    var cash = budget - deployed;

    double objective(List<int> qty, double remainingCash) {
      var error = (remainingCash / budget) * (remainingCash / budget);
      for (var i = 0; i < constituents.length; i++) {
        final value = qty[i] * normalizedPrices[constituents[i].symbol.trim().toUpperCase()]!;
        final delta = (value - targetValues[i]) / budget;
        error += delta * delta;
      }
      return error;
    }

    var currentError = objective(quantities, cash);
    var iterations = 0;
    while (iterations < 100000) {
      var bestIndex = -1;
      var bestError = currentError;
      var bestSpend = 0.0;

      for (var i = 0; i < constituents.length; i++) {
        final price = normalizedPrices[constituents[i].symbol.trim().toUpperCase()]!;
        if (price > cash + 0.000001) continue;
        quantities[i]++;
        final candidateCash = cash - price;
        final candidateError = objective(quantities, candidateCash);
        quantities[i]--;
        if (candidateError < bestError - 1e-12 ||
            ((candidateError - bestError).abs() <= 1e-12 &&
                candidateError < currentError &&
                price > bestSpend)) {
          bestIndex = i;
          bestError = candidateError;
          bestSpend = price;
        }
      }

      if (bestIndex < 0) break;
      final price =
          normalizedPrices[constituents[bestIndex].symbol.trim().toUpperCase()]!;
      quantities[bestIndex]++;
      deployed += price;
      cash -= price;
      currentError = bestError;
      iterations++;
    }

    // Greedy purchases can leave a locally poor mix when an expensive
    // share consumes cash that could be reallocated to a better combination.
    // Improve the solution with one-for-one exchanges while preserving the
    // budget and integer-share constraints.
    var exchangeIterations = 0;
    while (exchangeIterations < 10000) {
      var bestSell = -1;
      var bestBuy = -1;
      var bestCash = cash;
      var bestError = currentError;

      for (var sell = 0; sell < constituents.length; sell++) {
        if (quantities[sell] <= 0) continue;
        final sellPrice =
            normalizedPrices[constituents[sell].symbol.trim().toUpperCase()]!;
        for (var buy = 0; buy < constituents.length; buy++) {
          if (buy == sell) continue;
          final buyPrice =
              normalizedPrices[constituents[buy].symbol.trim().toUpperCase()]!;
          final candidateCash = cash + sellPrice - buyPrice;
          if (candidateCash < -0.000001) continue;

          quantities[sell]--;
          quantities[buy]++;
          final candidateError = objective(
            quantities,
            candidateCash < 0 ? 0 : candidateCash,
          );
          quantities[sell]++;
          quantities[buy]--;

          if (candidateError < bestError - 1e-12) {
            bestSell = sell;
            bestBuy = buy;
            bestCash = candidateCash < 0 ? 0 : candidateCash;
            bestError = candidateError;
          }
        }
      }

      if (bestSell < 0) break;
      quantities[bestSell]--;
      quantities[bestBuy]++;
      cash = bestCash;
      deployed = budget - cash;
      currentError = bestError;
      exchangeIterations++;
    }

    final lines = <BasketAllocationLine>[];
    for (var i = 0; i < constituents.length; i++) {
      final item = constituents[i];
      final price = normalizedPrices[item.symbol.trim().toUpperCase()]!;
      final allocated = quantities[i] * price;
      lines.add(BasketAllocationLine(
        constituent: item,
        price: price,
        quantity: quantities[i],
        targetValue: targetValues[i],
        allocatedValue: allocated,
      ));
    }

    return BasketAllocation(
      budget: budget,
      deployed: deployed,
      cashRemaining: cash < 0.005 ? 0 : cash,
      lines: lines,
    );
  }

  /// Theoretical minimum to buy at least one share of every constituent
  /// while preserving the target weights as capital proportions.
  double theoreticalMinimum({
    required List<BasketConstituent> constituents,
    required Map<String, double> prices,
  }) {
    if (constituents.isEmpty) {
      throw ArgumentError('At least one constituent is required.');
    }
    final totalWeight =
        constituents.fold<double>(0, (sum, item) => sum + item.targetWeight);
    if (!totalWeight.isFinite ||
        totalWeight <= 0 ||
        constituents.any((item) =>
            !item.targetWeight.isFinite || item.targetWeight <= 0)) {
      throw ArgumentError('Target weights must be finite and positive.');
    }
    final symbols = constituents
        .map((item) => item.symbol.trim().toUpperCase())
        .toList();
    if (symbols.any((symbol) => symbol.isEmpty) ||
        symbols.toSet().length != symbols.length) {
      throw ArgumentError('Stock symbols must be non-empty and unique.');
    }
    final normalizedPrices = <String, double>{};
    for (final entry in prices.entries) {
      final key = entry.key.trim().toUpperCase();
      if (key.isNotEmpty) normalizedPrices[key] = entry.value;
    }
    var minimum = 0.0;
    for (final item in constituents) {
      final price = normalizedPrices[item.symbol.trim().toUpperCase()];
      if (price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('A valid price is required for ${item.symbol}.');
      }
      final weight = item.targetWeight / totalWeight;
      final required = price / weight;
      if (required > minimum) minimum = required;
    }
    return minimum;
  }
}
