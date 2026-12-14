/// Pure matching logic used before a basket tradebook rebuild.
///
/// Each saved rebalance fill must resolve to exactly one broker execution row.
/// This is deliberately fail-closed: a missing or ambiguous match prevents
/// the caller's database transaction from replacing existing holdings.
class RebalanceFillReconciler {
  const RebalanceFillReconciler._();

  static Map<String, String> reconcile({
    required List<Map<String, Object?>> trackedFills,
    required List<Map<String, Object?>> trades,
  }) {
    final reconciled = <String, String>{};
    final usedBrokerRows = <int>{};

    for (final fill in trackedFills) {
      final brokerReference = (fill['source_trade_id'] as String).trim();
      final candidates = <int>[];

      for (var i = 0; i < trades.length; i++) {
        final trade = trades[i];
        final tradeDate = (trade['executed_at'] as DateTime).toLocal();
        final fillDate =
            DateTime.parse(fill['executed_at'] as String).toLocal();
        final sameCalendarDate = tradeDate.year == fillDate.year &&
            tradeDate.month == fillDate.month &&
            tradeDate.day == fillDate.day;
        final sameBrokerExecution =
            (trade['broker_trade_id'] as String? ?? '').trim() ==
                brokerReference &&
            (trade['symbol'] as String).trim().toUpperCase() ==
                fill['symbol'] &&
            ((trade['exchange'] as String?) ?? 'NSE')
                    .trim()
                    .toUpperCase() ==
                fill['exchange'] &&
            (trade['side'] as String).trim().toUpperCase() == fill['side'] &&
            (trade['quantity'] as num).toInt() ==
                (fill['quantity'] as num).toInt() &&
            ((trade['price'] as num).toDouble() -
                        (fill['price'] as num).toDouble())
                    .abs() <
                0.000001 &&
            sameCalendarDate;
        if (sameBrokerExecution) candidates.add(i);
      }

      if (candidates.length != 1) {
        throw StateError(
          'Cannot reconcile saved rebalance fill $brokerReference: expected exactly one matching broker trade in the uploaded file, found ${candidates.length}. No holdings were changed.',
        );
      }

      final index = candidates.single;
      if (!usedBrokerRows.add(index)) {
        throw StateError(
          'One broker trade row matches more than one saved rebalance fill: $brokerReference.',
        );
      }
      reconciled[fill['transaction_id'] as String] =
          trades[index]['transaction_id'] as String;
    }

    return reconciled;
  }
}
