import 'basket_models.dart';

enum RebalanceMode { full, buyOnly }

class RebalanceLine {
  final BasketConstituent constituent;
  final int currentQuantity;
  final double targetValue;
  final int proposedBuy;
  final int proposedSell;
  final int projectedQuantity;
  final double projectedValue;

  const RebalanceLine({
    required this.constituent,
    required this.currentQuantity,
    required this.targetValue,
    required this.proposedBuy,
    required this.proposedSell,
    required this.projectedQuantity,
    required this.projectedValue,
  });

  double get deviation => projectedValue - targetValue;
}

class RebalancePlan {
  final RebalanceMode mode;
  final double startingHoldingsValue;
  final double additionalCash;
  final double sellProceeds;
  final double buyValue;
  final double cashRemaining;
  final List<RebalanceLine> lines;

  const RebalancePlan({
    required this.mode,
    required this.startingHoldingsValue,
    required this.additionalCash,
    required this.sellProceeds,
    required this.buyValue,
    required this.cashRemaining,
    required this.lines,
  });

  double get projectedPortfolioValue =>
      lines.fold<double>(0, (sum, line) => sum + line.projectedValue) +
      cashRemaining;
}

/// Produces a proposal only. It never places orders or changes the ledger.
/// All maps accept EXCHANGE::SYMBOL keys. Bare symbols remain supported as
/// a backwards-compatible NSE-only shorthand.
class RebalanceEngine {
  const RebalanceEngine();

  static String keyFor(String exchange, String symbol) =>
      '${exchange.trim().toUpperCase()}::${symbol.trim().toUpperCase()}';

  String _mapKey(String key) {
    final parts = key.split('::');
    if (parts.length == 2) return keyFor(parts[0], parts[1]);
    return keyFor('NSE', key);
  }

  double? _price(Map<String, double> prices, String key, String symbol) =>
      prices[key] ?? (key.startsWith('NSE::') ? prices[symbol] : null);

  RebalancePlan calculate({
    required List<BasketConstituent> targets,
    required Map<String, int> currentQuantities,
    required Map<String, double> prices,
    required double additionalCash,
    required RebalanceMode mode,
  }) {
    if (targets.isEmpty) throw ArgumentError('At least one target is required.');
    if (!additionalCash.isFinite || additionalCash < 0) {
      throw ArgumentError('Additional cash cannot be negative.');
    }
    final totalWeight =
        targets.fold<double>(0, (sum, item) => sum + item.targetWeight);
    if ((totalWeight - 100).abs() > 0.05 ||
        targets.any((item) =>
            !item.targetWeight.isFinite ||
            item.targetWeight <= 0 ||
            item.targetWeight > 100)) {
      throw ArgumentError('Target weights must total 100%.');
    }

    final seen = <String>{};
    var holdingsValue = 0.0;
    final quantities = <String, int>{};
    final priceByKey = <String, double>{};
    final symbolByKey = <String, String>{};
    final exchangeByKey = <String, String>{};

    for (final entry in currentQuantities.entries) {
      final key = _mapKey(entry.key);
      final parts = key.split('::');
      final exchange = parts[0];
      final symbol = parts[1];
      final price = _price(prices, key, symbol);
      if (symbol.isEmpty || entry.value < 0 ||
          price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('Invalid price or holding for $key.');
      }
      if (quantities.containsKey(key)) {
        throw ArgumentError('Duplicate holding key: $key.');
      }
      quantities[key] = entry.value;
      priceByKey[key] = price;
      symbolByKey[key] = symbol;
      exchangeByKey[key] = exchange;
      holdingsValue += entry.value * price;
    }

    for (final item in targets) {
      final symbol = item.symbol.trim().toUpperCase();
      final exchange = item.exchange.trim().toUpperCase();
      final key = keyFor(exchange, symbol);
      final price = _price(prices, key, symbol);
      if (symbol.isEmpty || (exchange != 'NSE' && exchange != 'BSE') ||
          !seen.add(key)) {
        throw ArgumentError('Target exchange/symbol pairs must be unique and valid.');
      }
      if (price == null || !price.isFinite || price <= 0) {
        throw ArgumentError('A valid price is required for $key.');
      }
      quantities.putIfAbsent(key, () => 0);
      priceByKey[key] = price;
      symbolByKey[key] = symbol;
      exchangeByKey[key] = exchange;
    }

    final targetPortfolioValue = holdingsValue + additionalCash;
    if (targetPortfolioValue <= 0 || !targetPortfolioValue.isFinite) {
      throw ArgumentError('Existing holdings or additional cash are required.');
    }
    final targetValues = <String, double>{
      for (final item in targets)
        keyFor(item.exchange, item.symbol):
            targetPortfolioValue * item.targetWeight / totalWeight,
    };

    var sellProceeds = 0.0;
    final sellQuantities = <String, int>{};
    if (mode == RebalanceMode.full) {
      for (final entry in quantities.entries.toList()) {
        final key = entry.key;
        final targetValue = targetValues[key] ?? 0;
        final targetQty = (targetValue / priceByKey[key]!).floor();
        final sellQty = (entry.value - targetQty).clamp(0, entry.value);
        if (sellQty > 0) {
          sellQuantities[key] = sellQty;
          quantities[key] = entry.value - sellQty;
          sellProceeds += sellQty * priceByKey[key]!;
        }
      }
    }

    var cash = additionalCash + sellProceeds;
    var buyValue = 0.0;

    double objective({String? incrementKey, double? remainingCash}) {
      final normalizedCash = (remainingCash ?? cash) / targetPortfolioValue;
      var error = normalizedCash * normalizedCash;
      for (final entry in quantities.entries) {
        final quantity = entry.value + (entry.key == incrementKey ? 1 : 0);
        final delta = quantity * priceByKey[entry.key]! -
            (targetValues[entry.key] ?? 0);
        final normalized = delta / targetPortfolioValue;
        error += normalized * normalized;
      }
      return error;
    }

    var currentError = objective();
    var iterations = 0;
    while (iterations < 100000) {
      String? bestKey;
      var bestError = currentError;
      for (final item in targets) {
        final key = keyFor(item.exchange, item.symbol);
        final price = priceByKey[key]!;
        if (price > cash + 0.000001) continue;
        final candidate = objective(
          incrementKey: key,
          remainingCash: cash - price,
        );
        if (candidate < bestError - 1e-12) {
          bestError = candidate;
          bestKey = key;
        }
      }
      if (bestKey == null) break;
      final price = priceByKey[bestKey]!;
      quantities[bestKey] = quantities[bestKey]! + 1;
      cash -= price;
      buyValue += price;
      currentError = bestError;
      iterations++;
    }

    final lines = targets.map((item) {
      final key = keyFor(item.exchange, item.symbol);
      final current = quantitiesFromInput(currentQuantities, key);
      final sell = sellQuantities[key] ?? 0;
      final projected = quantities[key]!;
      final bought = projected - (current - sell);
      return RebalanceLine(
        constituent: item,
        currentQuantity: current,
        targetValue: targetValues[key]!,
        proposedBuy: bought,
        proposedSell: sell,
        projectedQuantity: projected,
        projectedValue: projected * priceByKey[key]!,
      );
    }).toList();

    for (final entry in currentQuantities.entries) {
      final key = _mapKey(entry.key);
      if (seen.contains(key)) continue;
      final parts = key.split('::');
      final sell = sellQuantities[key] ?? 0;
      final projected = quantities[key]!;
      lines.add(RebalanceLine(
        constituent: BasketConstituent(
          symbol: parts[1],
          name: parts[1],
          targetWeight: 0,
          exchange: parts[0],
        ),
        currentQuantity: entry.value,
        targetValue: 0,
        proposedBuy: 0,
        proposedSell: sell,
        projectedQuantity: projected,
        projectedValue: projected * priceByKey[key]!,
      ));
    }

    return RebalancePlan(
      mode: mode,
      startingHoldingsValue: holdingsValue,
      additionalCash: additionalCash,
      sellProceeds: sellProceeds,
      buyValue: buyValue,
      cashRemaining: cash < 0.005 ? 0 : cash,
      lines: lines,
    );
  }

  int quantitiesFromInput(Map<String, int> input, String key) {
    if (input.containsKey(key)) return input[key]!;
    final symbol = key.split('::').last;
    return input[symbol] ?? 0;
  }
}
