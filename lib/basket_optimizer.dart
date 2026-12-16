import 'basket_models.dart';

/// Whole-share basket allocator.
///
/// It minimises squared allocation error against the requested budget,
/// including unspent cash as an allocation bucket. This prevents the
/// optimiser from claiming a perfect match merely by buying one stock.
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
    for (final item in constituents) {
      final symbol = item.symbol.trim().toUpperCase();
      if (symbol.isEmpty || !symbols.add(symbol)) {
        throw ArgumentError('Stock symbols must be non-empty and unique.');
      }
      final price = prices[symbol];
      if (price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('A valid price is required for $symbol.');
      }
    }

    final quantities = List<int>.filled(constituents.length, 0);
    final targetValues = constituents
        .map((item) => budget * item.targetWeight / totalWeight)
        .toList();
    var deployed = 0.0;
    var cash = budget;

    double objective(List<int> qty, double remainingCash) {
      var error = (remainingCash / budget) * (remainingCash / budget);
      for (var i = 0; i < constituents.length; i++) {
        final value = qty[i] * prices[constituents[i].symbol.toUpperCase()]!;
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
        final price = prices[constituents[i].symbol.toUpperCase()]!;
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
          prices[constituents[bestIndex].symbol.toUpperCase()]!;
      quantities[bestIndex]++;
      deployed += price;
      cash -= price;
      currentError = bestError;
      iterations++;
    }

    final lines = <BasketAllocationLine>[];
    for (var i = 0; i < constituents.length; i++) {
      final item = constituents[i];
      final price = prices[item.symbol.toUpperCase()]!;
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
    if (totalWeight <= 0) throw ArgumentError('Invalid target weights.');
    var minimum = 0.0;
    for (final item in constituents) {
      final price = prices[item.symbol.toUpperCase()];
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
