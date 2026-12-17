import '../basket_models.dart';

/// Common contract for quote sources used by basket construction and holdings.
abstract interface class MarketPriceProvider {
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols);

  void close();
}

/// A deterministic provider for user-entered prices. It never invents a quote
/// for a symbol that has no valid override.
class ManualMarketPriceProvider implements MarketPriceProvider {
  final Map<String, double> _prices;
  final DateTime Function() _clock;

  ManualMarketPriceProvider(
    Map<String, double> prices, {
    DateTime Function()? clock,
  })  : _prices = {
          for (final entry in prices.entries)
            if (_validSymbol(entry.key) &&
                entry.value.isFinite &&
                entry.value > 0)
              _normalise(entry.key): entry.value,
        },
        _clock = clock ?? DateTime.now;

  static String _normalise(String symbol) => symbol.trim().toUpperCase();

  static bool _validSymbol(String symbol) =>
      RegExp(r'^[A-Za-z0-9&_-]+$').hasMatch(symbol.trim());

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final now = _clock();
    return {
      for (final raw in symbols)
        if (_prices.containsKey(_normalise(raw)))
          _normalise(raw): BasketPrice(
            symbol: _normalise(raw),
            price: _prices[_normalise(raw)]!,
            fetchedAt: now,
            source: 'Manual override',
            isDelayed: null,
          ),
    };
  }

  @override
  void close() {}
}

/// Uses providers in priority order. Earlier sources win, so manual overrides
/// can take precedence over public market data without losing fallback quotes.
class PriorityMarketPriceProvider implements MarketPriceProvider {
  final List<MarketPriceProvider> providers;

  PriorityMarketPriceProvider(this.providers);

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final output = <String, BasketPrice>{};
    for (final provider in providers) {
      final missing = symbols
          .map((symbol) => symbol.trim().toUpperCase())
          .where((symbol) => !output.containsKey(symbol))
          .toList();
      if (missing.isEmpty) break;
      final quotes = await provider.fetchQuotes(missing);
      for (final entry in quotes.entries) {
        final key = entry.key.trim().toUpperCase();
        final quote = entry.value;
        if (missing.contains(key) &&
            quote.price.isFinite &&
            quote.price > 0) {
          output[key] = quote;
        }
      }
    }
    return output;
  }

  @override
  void close() {
    for (final provider in providers) {
      provider.close();
    }
  }
}
