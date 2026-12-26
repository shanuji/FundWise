import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/portfolio_allocation.dart';

void main() {
  test('keeps basket assignments separate from physical holdings', () {
    final book = PortfolioAllocationBook();
    book.setAllocations(
      symbol: 'infy',
      holdingQuantity: 20,
      basketQuantities: {'growth': 8, 'dividend': 5},
    );
    expect(book.allocatedQuantity('INFY'), 13);
    expect(book.unallocatedQuantity('INFY', 20), 7);
    expect(book.allocationsFor('INFY'), {'growth': 8, 'dividend': 5});
  });

  test('rejects allocations greater than broker holdings', () {
    final book = PortfolioAllocationBook();
    expect(
      () => book.setAllocations(
        symbol: 'INFY',
        holdingQuantity: 10,
        basketQuantities: {'growth': 8, 'dividend': 3},
      ),
      throwsArgumentError,
    );
  });

  test('serialises and restores basket assignments', () {
    final book = PortfolioAllocationBook(
      allocations: {'INFY': {'growth': 4}},
    );
    final restored = PortfolioAllocationBook.fromJson(book.toJson());
    expect(restored.allocationsFor('INFY'), {'growth': 4});
    expect(restored.unallocatedQuantity('INFY', 10), 6);
  });

  test('ignores fractional, infinite and unnamed persisted allocations', () {
    final restored = PortfolioAllocationBook.fromJson({
      'INFY': {'growth': 2, 'fractional': 1.5, 'infinite': double.infinity, '': 4},
      '': {'growth': 9},
    });
    expect(restored.allocationsFor('INFY'), {'growth': 2});
    expect(restored.allocationsFor(''), isEmpty);
  });

  test('removes a deleted basket while preserving other assignments', () {
    final book = PortfolioAllocationBook(
      allocations: {
        'INFY': {'growth': 4, 'income': 3},
        'TCS': {'growth': 2},
      },
    );
    book.removeBasket('growth');
    expect(book.allocationsFor('INFY'), {'income': 3});
    expect(book.allocationsFor('TCS'), isEmpty);
    expect(book.allocatedQuantity('INFY'), 3);
    expect(book.unallocatedQuantity('TCS', 2), 2);
  });
  test('rejects blank and whitespace-colliding basket IDs', () {
    final book = PortfolioAllocationBook();
    expect(
      () => book.setAllocations(
        symbol: 'INFY',
        holdingQuantity: 10,
        basketQuantities: {'': 1},
      ),
      throwsArgumentError,
    );
    expect(
      () => book.setAllocations(
        symbol: 'INFY',
        holdingQuantity: 10,
        basketQuantities: {'growth': 1, ' growth ': 2},
      ),
      throwsArgumentError,
    );
    expect(
      () => book.setAllocations(
        symbol: 'INFY',
        holdingQuantity: 10,
        basketQuantities: {'growth': 0, ' growth ': 2},
      ),
      throwsArgumentError,
    );
  });

  test('prefills all broker shares into first basket on first allocation', () {
    expect(
      PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: ['teji', 'growth'],
        existing: {},
        holdingQuantity: 3,
      ),
      {'teji': 3, 'growth': 0},
    );
  });

  test('preserves existing assignments and prefills only remaining shares', () {
    expect(
      PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: ['teji', 'growth', 'income'],
        existing: {'growth': 2, 'income': 1},
        holdingQuantity: 7,
      ),
      {'teji': 4, 'growth': 2, 'income': 1},
    );
  });

  test('does not add shares when existing assignments exceed latest holding', () {
    expect(
      PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: ['teji', 'growth'],
        existing: {'growth': 5},
        holdingQuantity: 3,
      ),
      {'teji': 0, 'growth': 5},
    );
  });

  test('does not let deleted or orphaned basket IDs consume suggested shares', () {
    expect(
      PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: ['active'],
        existing: {'deleted-basket': 3},
        holdingQuantity: 5,
      ),
      {'active': 5},
    );
  });

  test('rejects duplicate or blank basket IDs in allocation suggestions', () {
    expect(
      () => PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: ['active', ' active '],
        existing: {},
        holdingQuantity: 5,
      ),
      throwsArgumentError,
    );
    expect(
      () => PortfolioAllocationBook.suggestedBasketQuantities(
        basketIds: [''],
        existing: {},
        holdingQuantity: 5,
      ),
      throwsArgumentError,
    );
  });

}
