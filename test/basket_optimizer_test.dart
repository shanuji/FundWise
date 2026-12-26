import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/basket_models.dart';
import 'package:basktiq/basket_optimizer.dart';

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

  test('uses share exchanges to improve a greedy allocation', () {
    final result = optimizer.calculate(
      budget: 393,
      constituents: [
        BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 43.2835820896),
        BasketConstituent(symbol: 'BBB', name: 'Beta', targetWeight: 47.7611940299),
        BasketConstituent(symbol: 'CCC', name: 'Gamma', targetWeight: 8.9552238805),
      ],
      prices: {'AAA': 27, 'BBB': 97, 'CCC': 32},
    );

    // Target-floor seeding finds a much closer integer allocation than
    // starting from zero and greedily buying only locally improving shares.
    expect(result.lines.map((line) => line.quantity).toList(), [6, 2, 1]);
    expect(result.deployed, closeTo(388, 0.001));
    expect(result.cashRemaining, closeTo(5, 0.001));
    expect(result.deployed + result.cashRemaining, closeTo(393, 0.001));
    expect(result.lines.every((line) => line.quantity >= 0), isTrue);
  });

  test('normalizes whitespace and case in symbols and price keys', () {
    final result = optimizer.calculate(
      budget: 1000,
      constituents: [
        BasketConstituent(symbol: ' aaa ', name: 'Alpha', targetWeight: 50),
        BasketConstituent(symbol: 'BbB', name: 'Beta', targetWeight: 50),
      ],
      prices: {'AAA': 100, ' bbb ': 100},
    );
    expect(result.lines.map((line) => line.quantity).toList(), [5, 5]);
    expect(result.deployed, closeTo(1000, 0.001));
  });

  test('normalizes symbols in theoretical minimum calculation', () {
    final minimum = optimizer.theoreticalMinimum(
      constituents: [
        BasketConstituent(symbol: ' aaa ', name: 'Alpha', targetWeight: 50),
        BasketConstituent(symbol: 'BbB', name: 'Beta', targetWeight: 50),
      ],
      prices: {'AAA': 100, ' bbb ': 100},
    );
    expect(minimum, closeTo(200, 0.001));
  });

  test('rejects invalid theoretical minimum weights and duplicate symbols', () {
    expect(
      () => optimizer.theoreticalMinimum(
        constituents: [
          BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 0),
        ],
        prices: {'AAA': 100},
      ),
      throwsArgumentError,
    );
    expect(
      () => optimizer.theoreticalMinimum(
        constituents: [
          BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 50),
          BasketConstituent(symbol: ' aaa ', name: 'Duplicate', targetWeight: 50),
        ],
        prices: {'AAA': 100},
      ),
      throwsArgumentError,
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
