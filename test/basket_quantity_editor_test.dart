import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/basket_models.dart';
import 'package:basktiq/basket_quantity_editor.dart';

void main() {
  const editor = BasketQuantityEditor();
  final base = BasketAllocation(
    budget: 10000,
    deployed: 9000,
    cashRemaining: 1000,
    lines: const [
      BasketAllocationLine(
        constituent: BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 50),
        price: 100,
        quantity: 45,
        targetValue: 5000,
        allocatedValue: 4500,
      ),
      BasketAllocationLine(
        constituent: BasketConstituent(symbol: 'BBB', name: 'Beta', targetWeight: 50),
        price: 100,
        quantity: 45,
        targetValue: 5000,
        allocatedValue: 4500,
      ),
    ],
  );

  test('recalculates all actual weights from edited quantities', () {
    final result = editor.apply(original: base, quantities: {'AAA': 60, 'BBB': 30});
    expect(result.deployed, 9000);
    expect(result.cashRemaining, 1000);
    expect(editor.actualWeightPercent(result, 'AAA'), closeTo(66.6666667, 0.0001));
    expect(editor.actualWeightPercent(result, 'BBB'), closeTo(33.3333333, 0.0001));
    final total = result.lines.fold<double>(
      0, (sum, line) => sum + editor.actualWeightPercent(result, line.constituent.symbol),
    );
    expect(total, closeTo(100, 0.000001));
  });

  test('rejects negative quantities and budgets exceeded by manual edits', () {
    expect(() => editor.apply(original: base, quantities: {'AAA': -1}), throwsArgumentError);
    expect(() => editor.apply(original: base, quantities: {'AAA': 100}), throwsArgumentError);
  });

  test('zero deployed value returns zero weights', () {
    final result = editor.apply(original: base, quantities: {'AAA': 0, 'BBB': 0});
    expect(result.deployed, 0);
    expect(editor.actualWeightPercent(result, 'AAA'), 0);
  });
}
