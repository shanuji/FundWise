import 'package:flutter_test/flutter_test.dart';
import 'package:equity_basket/basket_models.dart';
import 'package:equity_basket/basket_optimizer.dart';

void main() {
  const optimizer = BasketOptimizer();
  final constituents = [
    BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 50),
    BasketConstituent(symbol: 'BBB', name: 'Beta', targetWeight: 30),
    BasketConstituent(symbol: 'CCC', name: 'Gamma', targetWeight: 20),
  ];
  final prices = {'AAA': 100.0, 'BBB': 150.0, 'CCC': 200.0};

  test('allocates only whole shares and never exceeds budget', () {
    final result = optimizer.calculate(
      budget: 10000,
      constituents: constituents,
      prices: prices,
    );
    expect(result.lines.every((line) => line.quantity >= 0), isTrue);
    expect(result.deployed, lessThanOrEqualTo(10000));
    expect(result.deployed + result.cashRemaining, closeTo(10000, 0.01));
    expect(result.lines.fold<double>(0, (sum, line) => sum + line.allocatedValue),
        closeTo(result.deployed, 0.01));
  });

  test('calculates theoretical one-share minimum from target weights', () {
    expect(
      optimizer.theoreticalMinimum(
        constituents: constituents,
        prices: prices,
      ),
      closeTo(1000, 0.01),
    );
  });

  test('rejects incomplete price maps', () {
    expect(
      () => optimizer.calculate(
        budget: 10000,
        constituents: constituents,
        prices: {'AAA': 100, 'BBB': 150},
      ),
      throwsArgumentError,
    );
  });
}
