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

}
