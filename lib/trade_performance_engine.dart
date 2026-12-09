import 'dart:math' as math;

/// Computes realised FIFO P&L and money-weighted return from dated ledger
/// transactions. External cash movements are intentionally separate from
/// securities trades; this engine reports a holdings-level trade XIRR.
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
    required double endingMarketValue,
    DateTime? valuationDate,
  }) {
    final rows = [...transactions]..sort((a, b) =>
        DateTime.parse(a['executed_at'] as String)
            .compareTo(DateTime.parse(b['executed_at'] as String)));
    final lots = <String, List<_Lot>>{};
    final flows = <({DateTime date, double amount})>[];
    var realised = 0.0;
    for (final row in rows) {
      final side = (row['side'] as String).toUpperCase();
      if (side != 'BUY' && side != 'SELL' && side != 'OPENING') continue;
      final symbol = '${row['basket_id'] ?? 'BASKET'}|${(row['symbol'] as String).toUpperCase()}';
      final quantity = (row['quantity'] as num).toDouble();
      final price = (row['price'] as num).toDouble();
      final charges = (row['charges'] as num?)?.toDouble() ?? 0;
      final date = DateTime.parse(row['executed_at'] as String).toLocal();
      final book = lots.putIfAbsent(symbol, () => []);
      if (side == 'BUY' || side == 'OPENING') {
        final unitCost = price + (quantity == 0 ? 0 : charges / quantity);
        book.add(_Lot(quantity, unitCost));
        flows.add((date: date, amount: -(quantity * price + charges)));
      } else {
        var remaining = quantity;
        var cost = 0.0;
        while (remaining > 0 && book.isNotEmpty) {
          final lot = book.first;
          final matched = math.min(remaining, lot.quantity).toDouble();
          cost += matched * lot.unitCost;
          lot.quantity -= matched;
          remaining -= matched;
          if (lot.quantity <= 0.0000001) book.removeAt(0);
        }
        // Do not manufacture realised P&L for an unmatched short sale.
        if (remaining > 0.0000001) {
          throw StateError('SELL history exceeds imported BUY lots for $symbol. Verify the tradebook start date and basket assignment.');
        }
        realised += quantity * price - charges - cost;
        flows.add((date: date, amount: quantity * price - charges));
      }
    }
    final end = valuationDate ?? DateTime.now();
    if (endingMarketValue > 0 && flows.isNotEmpty) {
      flows.add((date: end, amount: endingMarketValue));
    }
    return TradePerformance(
      realisedPnl: realised,
      xirrPercent: _xirr(flows),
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
