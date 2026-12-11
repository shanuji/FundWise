import 'dart:math' as math;

/// Computes realised FIFO P&L and money-weighted return from dated ledger
/// transactions. Internal basket transfers move FIFO lots without creating
/// cash flows or realised profit/loss.
class TradePerformance {
  final double realisedPnl;
  final double? xirrPercent;

  const TradePerformance({required this.realisedPnl, required this.xirrPercent});
}

class _Lot {
  double quantity;
  final double unitCost;
  _Lot(this.quantity, this.unitCost);
}

class TradePerformanceEngine {
  static TradePerformance calculate({
    required List<Map<String, Object?>> transactions,
    required double? endingMarketValue,
    DateTime? valuationDate,
  }) {
    final rows = [...transactions]..sort((a, b) {
      final byDate = DateTime.parse(a['executed_at'] as String)
          .compareTo(DateTime.parse(b['executed_at'] as String));
      if (byDate != 0) return byDate;
      final aSide = (a['side'] as String).toUpperCase();
      final bSide = (b['side'] as String).toUpperCase();
      if (aSide == 'TRANSFER_OUT' && bSide == 'TRANSFER_IN') return -1;
      if (aSide == 'TRANSFER_IN' && bSide == 'TRANSFER_OUT') return 1;
      // Deterministic tie-break for broker fills sharing an execution time.
      // Tradebook import IDs are zero-padded source-row sequence numbers.
      return (a['id']?.toString() ?? '').compareTo(b['id']?.toString() ?? '');
    });
    final lots = <String, List<_Lot>>{};
    final pendingTransfers = <String, List<_Lot>>{};
    final flows = <({DateTime date, double amount})>[];
    var realised = 0.0;

    for (final row in rows) {
      final side = (row['side'] as String).toUpperCase();
      if (!const {'BUY', 'SELL', 'OPENING', 'TRANSFER_OUT', 'TRANSFER_IN'}
          .contains(side)) {
        continue;
      }
      final basketId = row['basket_id']?.toString() ?? 'BASKET';
      final exchange = (row['exchange']?.toString().trim().toUpperCase().isNotEmpty ?? false)
          ? row['exchange']!.toString().trim().toUpperCase()
          : 'NSE';
      final symbol = '$basketId|$exchange|${(row['symbol'] as String).toUpperCase()}';
      final quantity = (row['quantity'] as num).toDouble();
      final price = (row['price'] as num).toDouble();
      final charges = (row['charges'] as num?)?.toDouble() ?? 0;
      final date = DateTime.parse(row['executed_at'] as String).toLocal();
      final book = lots.putIfAbsent(symbol, () => <_Lot>[]);

      if (side == 'BUY' || side == 'OPENING') {
        final unitCost = price + charges / quantity;
        book.add(_Lot(quantity, unitCost));
        flows.add((date: date, amount: -(quantity * price + charges)));
      } else if (side == 'TRANSFER_OUT') {
        final transferKey = (row['id'] as String).replaceFirst(RegExp(r'-OUT$'), '');
        var remaining = quantity;
        final movedLots = <_Lot>[];
        while (remaining > 0.0000001 && book.isNotEmpty) {
          final lot = book.first;
          final moved = math.min(remaining, lot.quantity).toDouble();
          movedLots.add(_Lot(moved, lot.unitCost));
          lot.quantity -= moved;
          remaining -= moved;
          if (lot.quantity <= 0.0000001) book.removeAt(0);
        }
        if (remaining > 0.0000001) {
          throw StateError('TRANSFER_OUT exceeds FIFO lots for $symbol. Check the basket ledger history.');
        }
        // A basket-only calculation sees the OUT row without its destination
        // row. The portfolio calculation sees both and carries exact lots.
        pendingTransfers[transferKey] = movedLots;
        // Treat a transfer as a basket-level outflow, not a portfolio cash
        // event. The matching IN below cancels it in portfolio XIRR.
        flows.add((date: date, amount: quantity * price));
      } else if (side == 'TRANSFER_IN') {
        final transferKey = (row['id'] as String).replaceFirst(RegExp(r'-IN$'), '');
        final movedLots = pendingTransfers.remove(transferKey);
        if (movedLots == null) {
          // Basket-only performance cannot see the source basket's lot rows;
          // the ledger records the source's weighted-average cost on the IN.
          book.add(_Lot(quantity, price));
        } else {
          book.addAll(movedLots);
        }
        flows.add((date: date, amount: -(quantity * price)));
      } else {
        var remaining = quantity;
        var cost = 0.0;
        while (remaining > 0.0000001 && book.isNotEmpty) {
          final lot = book.first;
          final matched = math.min(remaining, lot.quantity).toDouble();
          cost += matched * lot.unitCost;
          lot.quantity -= matched;
          remaining -= matched;
          if (lot.quantity <= 0.0000001) book.removeAt(0);
        }
        if (remaining > 0.0000001) {
          throw StateError('SELL history exceeds imported BUY lots for $symbol. Verify the tradebook start date and basket assignment.');
        }
        realised += quantity * price - charges - cost;
        flows.add((date: date, amount: quantity * price - charges));
      }
    }

    final end = valuationDate ?? DateTime.now();
    if (endingMarketValue != null && endingMarketValue > 0 && flows.isNotEmpty) {
      flows.add((date: end, amount: endingMarketValue));
    }
    return TradePerformance(
      realisedPnl: realised,
      xirrPercent: endingMarketValue == null ? null : _xirr(flows),
    );
  }

  static double? _xirr(List<({DateTime date, double amount})> flows) {
    if (flows.length < 2 || !flows.any((f) => f.amount < 0) ||
        !flows.any((f) => f.amount > 0)) return null;
    flows.sort((a, b) => a.date.compareTo(b.date));
    final start = flows.first.date;
    double npv(double rate) => flows.fold<double>(0, (sum, flow) {
      final years = flow.date.difference(start).inSeconds /
          (365.0 * 24 * 60 * 60);
      return sum + flow.amount / math.pow(1 + rate, years);
    });
    var low = -0.9999;
    var high = 10.0;
    var lowValue = npv(low);
    var highValue = npv(high);
    while (lowValue.sign == highValue.sign && high < 100000) {
      high *= 2;
      highValue = npv(high);
    }
    if (lowValue.sign == highValue.sign) return null;
    for (var i = 0; i < 160; i++) {
      final mid = (low + high) / 2;
      final value = npv(mid);
      if (value.abs() < 0.000001) return mid * 100;
      if (value.sign == lowValue.sign) {
        low = mid;
        lowValue = value;
      } else {
        high = mid;
        highValue = value;
      }
    }
    return ((low + high) / 2) * 100;
  }
}
