import 'basket_models.dart';

/// Recalculates actual holding weights from editable whole-share quantities.
/// Weights are based on deployed value (not target weights) and therefore
/// always sum to 100% when at least one share is held.
class BasketQuantityEditor {
  const BasketQuantityEditor();

  BasketAllocation apply({
    required BasketAllocation original,
    required Map<String, int> quantities,
  }) {
    final lines = <BasketAllocationLine>[];
    var deployed = 0.0;
    for (final line in original.lines) {
      final symbol = line.constituent.symbol.trim().toUpperCase();
      final quantity = quantities[symbol] ?? line.quantity;
      if (quantity < 0) {
        throw ArgumentError.value(quantity, 'quantity', 'Cannot be negative.');
      }
      final value = quantity * line.price;
      deployed += value;
      lines.add(BasketAllocationLine(
        constituent: line.constituent,
        price: line.price,
        quantity: quantity,
        targetValue: line.targetValue,
        allocatedValue: value,
      ));
    }
    if (deployed > original.budget + 0.000001) {
      throw ArgumentError('Edited quantities exceed the investment budget.');
    }
    return BasketAllocation(
      budget: original.budget,
      deployed: deployed,
      cashRemaining: (original.budget - deployed).abs() < 0.005
          ? 0
          : original.budget - deployed,
      lines: lines,
    );
  }

  double actualWeightPercent(BasketAllocation allocation, String symbol) {
    if (allocation.deployed <= 0) return 0;
    final key = symbol.trim().toUpperCase();
    final line = allocation.lines.firstWhere(
      (line) => line.constituent.symbol.trim().toUpperCase() == key,
    );
    return line.allocatedValue / allocation.deployed * 100;
  }
}
