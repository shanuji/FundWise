import 'package:basktiq/data/rebalance_fill_reconciler.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _fill({
  String transactionId = 'MANUAL-1',
  String brokerId = 'TRD-101',
  String symbol = 'ABC',
  String exchange = 'NSE',
  String side = 'BUY',
  int quantity = 5,
  double price = 100,
  String executedAt = '2026-12-01T10:00:00.000',
}) => {
      'transaction_id': transactionId,
      'source_trade_id': brokerId,
      'symbol': symbol,
      'exchange': exchange,
      'side': side,
      'quantity': quantity,
      'price': price,
      'executed_at': executedAt,
    };

Map<String, Object?> _trade({
  String transactionId = 'HIST-1',
  String brokerId = 'TRD-101',
  String symbol = 'ABC',
  String exchange = 'NSE',
  String side = 'BUY',
  int quantity = 5,
  double price = 100,
  DateTime? executedAt,
}) => {
      'transaction_id': transactionId,
      'broker_trade_id': brokerId,
      'symbol': symbol,
      'exchange': exchange,
      'side': side,
      'quantity': quantity,
      'price': price,
      'executed_at': executedAt ?? DateTime(2026, 12, 1, 15, 30),
    };

void main() {
  group('RebalanceFillReconciler', () {
    test('relinks a fill to the unique broker transaction on the same date', () {
      final result = RebalanceFillReconciler.reconcile(
        trackedFills: [_fill()],
        trades: [
          _trade(
            executedAt: DateTime(2026, 12, 1, 15, 30),
          ),
        ],
      );

      expect(result, {'MANUAL-1': 'HIST-1'});
    });

    test('rejects a missing broker execution without returning a mapping', () {
      expect(
        () => RebalanceFillReconciler.reconcile(
          trackedFills: [_fill()],
          trades: [_trade(brokerId: 'OTHER')],
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('found 0'),
          ),
        ),
      );
    });

    test('rejects ambiguous duplicate broker execution rows', () {
      expect(
        () => RebalanceFillReconciler.reconcile(
          trackedFills: [_fill()],
          trades: [
            _trade(transactionId: 'HIST-1'),
            _trade(transactionId: 'HIST-2'),
          ],
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('found 2'),
          ),
        ),
      );
    });

    test('requires exchange, side, quantity, price and trade date to match', () {
      final mismatches = [
        _trade(exchange: 'BSE'),
        _trade(side: 'SELL'),
        _trade(quantity: 4),
        _trade(price: 100.01),
        _trade(executedAt: DateTime(2026, 12, 2, 9, 15)),
      ];

      for (final trade in mismatches) {
        expect(
          () => RebalanceFillReconciler.reconcile(
            trackedFills: [_fill()],
            trades: [trade],
          ),
          throwsA(isA<StateError>()),
        );
      }
    });

    test('does not let one broker row satisfy two saved fills', () {
      expect(
        () => RebalanceFillReconciler.reconcile(
          trackedFills: [
            _fill(transactionId: 'MANUAL-1'),
            _fill(transactionId: 'MANUAL-2'),
          ],
          trades: [_trade()],
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('more than one saved rebalance fill'),
          ),
        ),
      );
    });

    test('accepts an empty set of tracked fills', () {
      expect(
        RebalanceFillReconciler.reconcile(
          trackedFills: [],
          trades: [_trade()],
        ),
        isEmpty,
      );
    });
  });
}
