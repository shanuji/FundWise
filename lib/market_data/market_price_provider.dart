import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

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

/// Manual overrides persisted locally and applied before the fallback feed.
/// This keeps a user-entered correction stable across app restarts and quote
/// refreshes, while still fetching every symbol without an override.
class PersistedManualPriceProvider implements MarketPriceProvider {
  static const preferenceKey = 'basktiq_manual_market_prices_v1';
  final MarketPriceProvider fallback;
  final DateTime Function() _clock;

  PersistedManualPriceProvider({
    required this.fallback,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static String _normalise(String symbol) => symbol.trim().toUpperCase();

  static Future<void> saveOverride(String symbol, double price) async {
    final key = _normalise(symbol);
    if (!RegExp(r'^[A-Z0-9&_-]+$').hasMatch(key) ||
        !price.isFinite || price <= 0) {
      throw ArgumentError('Enter a valid NSE symbol and a positive price.');
    }
    final prefs = await SharedPreferences.getInstance();
    final prices = await loadOverrides();
    prices[key] = price;
    await prefs.setString(preferenceKey, jsonEncode(prices));
  }

  static Future<void> removeOverride(String symbol) async {
    final prefs = await SharedPreferences.getInstance();
    final prices = await loadOverrides();
    prices.remove(_normalise(symbol));
    await prefs.setString(preferenceKey, jsonEncode(prices));
  }

  static Future<Map<String, double>> loadOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(preferenceKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final overrides = <String, double>{};
      for (final entry in decoded.entries) {
        final symbol = _normalise(entry.key.toString());
        final value = entry.value;
        if (RegExp(r'^[A-Z0-9&_-]+$').hasMatch(symbol) &&
            value is num &&
            value.toDouble().isFinite &&
            value > 0) {
          overrides[symbol] = value.toDouble();
        }
      }
      return overrides;
    } catch (_) {
      return {};
    }
  }

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final overrides = await loadOverrides();
    final now = _clock();
    final output = <String, BasketPrice>{
      for (final raw in symbols)
        if (overrides.containsKey(_normalise(raw)))
          _normalise(raw): BasketPrice(
            symbol: _normalise(raw),
            price: overrides[_normalise(raw)]!,
            fetchedAt: now,
            source: 'Manual override',
            isDelayed: null,
          ),
    };
    final missing = symbols
        .map(_normalise)
        .where((symbol) => !output.containsKey(symbol))
        .toList();
    if (missing.isNotEmpty) {
      final quotes = await fallback.fetchQuotes(missing);
      for (final entry in quotes.entries) {
        final key = _normalise(entry.key);
        final quote = entry.value;
        if (missing.contains(key) && quote.price.isFinite && quote.price > 0) {
          output[key] = quote;
        }
      }
    }
    return output;
  }

  @override
  void close() => fallback.close();
}
).hasMatch(_normalise(entry.key.toString())) &&
            entry.value is num &&
            (entry.value as num).toDouble().isFinite &&
            (entry.value as num) > 0)
          _normalise(entry.key.toString()): (entry.value as num).toDouble(),
    };
  }

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final overrides = await loadOverrides();
    final now = _clock();
    final output = <String, BasketPrice>{
      for (final raw in symbols)
        if (overrides.containsKey(_normalise(raw)))
          _normalise(raw): BasketPrice(
            symbol: _normalise(raw),
            price: overrides[_normalise(raw)]!,
            fetchedAt: now,
            source: 'Manual override',
            isDelayed: null,
          ),
    };
    final missing = symbols
        .map(_normalise)
        .where((symbol) => !output.containsKey(symbol))
        .toList();
    if (missing.isNotEmpty) {
      final quotes = await fallback.fetchQuotes(missing);
      for (final entry in quotes.entries) {
        final key = _normalise(entry.key);
        final quote = entry.value;
        if (missing.contains(key) && quote.price.isFinite && quote.price > 0) {
          output[key] = quote;
        }
      }
    }
    return output;
  }

  @override
  void close() => fallback.close();
}
