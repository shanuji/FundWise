import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/basket_models.dart';
import 'package:basktiq/rebalance_engine.dart';

void main() {
  const engine = RebalanceEngine();
  const targets = [
    BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 49.5),
    BasketConstituent(symbol: 'BBB', name: 'Beta', targetWeight: 49.5),
  ];
  const prices = {'AAA': 100.0, 'BBB': 100.0};

  test('full rebalance sells overweight basket shares and buys underweight', () {
    final plan = engine.calculate(
      targets: targets,
      currentQuantities: const {'AAA': 10, 'BBB': 0},
      prices: prices,
      additionalCash: 0,
      mode: RebalanceMode.full,
    );

    expect(plan.lines[0].proposedSell, 5);
    expect(plan.lines[1].proposedBuy, 5);
    expect(plan.lines[0].projectedQuantity, 5);
    expect(plan.lines[1].projectedQuantity, 5);
    expect(plan.cashRemaining, closeTo(0, 0.001));
  });

  test('buy-only rebalance never sells existing shares', () {
    final plan = engine.calculate(
      targets: targets,
      currentQuantities: const {'AAA': 10, 'BBB': 0},
      prices: prices,
      additionalCash: 500,
      mode: RebalanceMode.buyOnly,
    );

    expect(plan.lines.every((line) => line.proposedSell == 0), isTrue);
    expect(plan.lines[0].projectedQuantity, greaterThanOrEqualTo(10));
    expect(plan.lines[1].proposedBuy, greaterThan(0));
    expect(plan.cashRemaining, greaterThanOrEqualTo(0));
  });

  test('full rebalance liquidates holdings removed from the target', () {
    final plan = engine.calculate(
      targets: const [
        BasketConstituent(symbol: 'BBB', name: 'Beta', targetWeight: 99),
      ],
      currentQuantities: const {'AAA': 4},
      prices: const {'AAA': 100.0, 'BBB': 100.0},
      additionalCash: 0,
      mode: RebalanceMode.full,
    );

    expect(plan.lines.first.constituent.symbol, 'BBB');
    expect(plan.lines.first.proposedBuy, 4);
    expect(plan.sellProceeds, 400);
    expect(plan.lines.last.constituent.symbol, 'AAA');
    expect(plan.lines.last.proposedSell, 4);
    expect(plan.lines.last.projectedQuantity, 0);
  });

  test('rejects a budget below zero and invalid target weights', () {
    expect(
      () => engine.calculate(
        targets: targets,
        currentQuantities: const {},
        prices: prices,
        additionalCash: -1,
        mode: RebalanceMode.full,
      ),
      throwsArgumentError,
    );
    expect(
      () => engine.calculate(
        targets: const [
          BasketConstituent(symbol: 'AAA', name: 'Alpha', targetWeight: 60),
        ],
        currentQuantities: const {},
        prices: prices,
        additionalCash: 0,
        mode: RebalanceMode.full,
      ),
      throwsArgumentError,
    );
  });
}
