class BasketConstituent {
  final String symbol;
  final String name;
  final double targetWeight;
  final String exchange;

  const BasketConstituent({
    required this.symbol,
    required this.name,
    required this.targetWeight,
    this.exchange = 'NSE',
  });

  String get allocationKey => '${exchange.trim().toUpperCase()}::${symbol.trim().toUpperCase()}';

  Map<String, Object?> toJson() => {
        'symbol': symbol,
        'name': name,
        'targetWeight': targetWeight,
        'exchange': exchange,
      };

  factory BasketConstituent.fromJson(Map<String, Object?> json) =>
      BasketConstituent(
        symbol: json['symbol'] as String,
        name: (json['name'] as String?) ?? (json['symbol'] as String),
        targetWeight: (json['targetWeight'] as num).toDouble(),
        exchange: (json['exchange'] as String?) ?? 'NSE',
      );
}

class BasketPrice {
  final String symbol;
  final double price;
  final DateTime fetchedAt;
  final String source;
  final bool? isDelayed;

  const BasketPrice({
    required this.symbol,
    required this.price,
    required this.fetchedAt,
    required this.source,
    this.isDelayed,
  });
}

class BasketAllocationLine {
  final BasketConstituent constituent;
  final double price;
  final int quantity;
  final double targetValue;
  final double allocatedValue;

  const BasketAllocationLine({
    required this.constituent,
    required this.price,
    required this.quantity,
    required this.targetValue,
    required this.allocatedValue,
  });

  double get deviation => allocatedValue - targetValue;
}

class BasketAllocation {
  final double budget;
  final double deployed;
  final double cashRemaining;
  final List<BasketAllocationLine> lines;

  const BasketAllocation({
    required this.budget,
    required this.deployed,
    required this.cashRemaining,
    required this.lines,
  });

  double get deploymentPercent =>
      budget <= 0 ? 0 : deployed / budget * 100;

  double get weightedAbsoluteDeviationPercent {
    if (budget <= 0) return 0;
    return lines.fold<double>(
          0,
          (sum, line) => sum + line.deviation.abs(),
        ) /
        budget *
        100;
  }
}
