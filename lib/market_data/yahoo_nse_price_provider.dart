import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../basket_models.dart';

/// No-key NSE quote adapter using Yahoo Finance's publicly accessible chart
/// endpoint. This is unofficial, may be delayed/rate-limited, and is not an
/// exchange-licensed feed. Quotes are always timestamped and source-labelled.
class YahooNsePriceProvider {
  final http.Client _client;
  final Duration timeout;

  YahooNsePriceProvider({http.Client? client, this.timeout = const Duration(seconds: 10)})
      : _client = client ?? http.Client();

  /// Backwards-compatible NSE-only lookup for existing callers.
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final exchangeQuotes = await fetchQuotesByExchange({'NSE': symbols});
    return {
      for (final entry in exchangeQuotes.entries)
        entry.key.substring('NSE::'.length): entry.value,
    };
  }

  /// Fetches each exchange independently. Returned keys are EXCHANGE::SYMBOL
  /// so a same-named NSE and BSE security can never share a quote by accident.
  Future<Map<String, BasketPrice>> fetchQuotesByExchange(
    Map<String, List<String>> symbolsByExchange,
  ) async {
    final requests = <({String exchange, String symbol})>[];
    for (final entry in symbolsByExchange.entries) {
      final exchange = entry.key.trim().toUpperCase();
      if (exchange != 'NSE' && exchange != 'BSE') continue;
      final unique = entry.value.map((s) => s.trim().toUpperCase())
          .where((s) => RegExp(r'^[A-Z0-9&_-]+    try {
      http.Response? response;
      for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
        final uri = Uri.https(host, '/v8/finance/chart/$ticker', {
          'range': '1d',
          'interval': '1m',
          'includePrePost': 'false',
        });
        final candidate = await _client.get(uri, headers: const {
          'Accept': 'application/json',
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
        }).timeout(timeout);
        if (candidate.statusCode == 200) {
          response = candidate;
          break;
        }
      }
      if (response == null) return null;
      final decoded = jsonDecode(response.body);
      final chart = decoded is Map ? decoded['chart'] : null;
      final results = chart is Map && chart['result'] is List ? chart['result'] as List : const <dynamic>[];
      final result = results.isEmpty ? null : results.first;
      if (result is! Map) return null;
      final meta = result['meta'];
      if (meta is! Map) return null;
      final rawPrice = meta['regularMarketPrice'];
      final price = rawPrice is num ? rawPrice.toDouble() : double.tryParse('$rawPrice');
      if (price == null || !price.isFinite || price <= 0) return null;
      final rawTime = meta['regularMarketTime'];
      final fetchedAt = rawTime is num
          ? DateTime.fromMillisecondsSinceEpoch(rawTime.toInt() * 1000, isUtc: true).toLocal()
          : DateTime.now();
      final marketState = meta['marketState']?.toString() ?? '';
      return BasketPrice(
        symbol: symbol,
        price: price,
        fetchedAt: fetchedAt,
        source: 'Yahoo Finance · $exchange (unofficial)',
        isDelayed: null,
      );
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
).hasMatch(s)).toSet();
      requests.addAll(unique.map((symbol) => (exchange: exchange, symbol: symbol)));
    }
    final output = <String, BasketPrice>{};
    // Small concurrency keeps the no-key endpoint from being hammered.
    for (var start = 0; start < requests.length; start += 5) {
      final batch = requests.skip(start).take(5).toList();
      final results = await Future.wait(batch.map(
        (request) => _fetchOne(request.symbol, request.exchange),
      ));
      for (var i = 0; i < results.length; i++) {
        final quote = results[i];
        if (quote != null) {
          output['${batch[i].exchange}::${quote.symbol}'] = quote;
        }
      }
    }
    return output;
  }

  /// Yahoo Finance uses .NS for NSE and .BO for BSE listings.
  static String? yahooTickerFor(String exchange, String symbol) {
    final normalizedExchange = exchange.trim().toUpperCase();
    final normalizedSymbol = symbol.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9&_-]+    try {
      http.Response? response;
      for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
        final uri = Uri.https(host, '/v8/finance/chart/$ticker', {
          'range': '1d',
          'interval': '1m',
          'includePrePost': 'false',
        });
        final candidate = await _client.get(uri, headers: const {
          'Accept': 'application/json',
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
        }).timeout(timeout);
        if (candidate.statusCode == 200) {
          response = candidate;
          break;
        }
      }
      if (response == null) return null;
      final decoded = jsonDecode(response.body);
      final chart = decoded is Map ? decoded['chart'] : null;
      final results = chart is Map && chart['result'] is List ? chart['result'] as List : const <dynamic>[];
      final result = results.isEmpty ? null : results.first;
      if (result is! Map) return null;
      final meta = result['meta'];
      if (meta is! Map) return null;
      final rawPrice = meta['regularMarketPrice'];
      final price = rawPrice is num ? rawPrice.toDouble() : double.tryParse('$rawPrice');
      if (price == null || !price.isFinite || price <= 0) return null;
      final rawTime = meta['regularMarketTime'];
      final fetchedAt = rawTime is num
          ? DateTime.fromMillisecondsSinceEpoch(rawTime.toInt() * 1000, isUtc: true).toLocal()
          : DateTime.now();
      final marketState = meta['marketState']?.toString() ?? '';
      return BasketPrice(
        symbol: symbol,
        price: price,
        fetchedAt: fetchedAt,
        source: 'Yahoo Finance · $exchange (unofficial)',
        isDelayed: null,
      );
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
).hasMatch(normalizedSymbol)) return null;
    if (normalizedExchange == 'NSE') return '$normalizedSymbol.NS';
    if (normalizedExchange == 'BSE') return '$normalizedSymbol.BO';
    return null;
  }

  Future<BasketPrice?> _fetchOne(String symbol, String exchange) async {
    final ticker = yahooTickerFor(exchange, symbol);
    if (ticker == null) return null;
    try {
      http.Response? response;
      for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
        final uri = Uri.https(host, '/v8/finance/chart/$ticker', {
          'range': '1d',
          'interval': '1m',
          'includePrePost': 'false',
        });
        final candidate = await _client.get(uri, headers: const {
          'Accept': 'application/json',
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
        }).timeout(timeout);
        if (candidate.statusCode == 200) {
          response = candidate;
          break;
        }
      }
      if (response == null) return null;
      final decoded = jsonDecode(response.body);
      final chart = decoded is Map ? decoded['chart'] : null;
      final results = chart is Map && chart['result'] is List ? chart['result'] as List : const <dynamic>[];
      final result = results.isEmpty ? null : results.first;
      if (result is! Map) return null;
      final meta = result['meta'];
      if (meta is! Map) return null;
      final rawPrice = meta['regularMarketPrice'];
      final price = rawPrice is num ? rawPrice.toDouble() : double.tryParse('$rawPrice');
      if (price == null || !price.isFinite || price <= 0) return null;
      final rawTime = meta['regularMarketTime'];
      final fetchedAt = rawTime is num
          ? DateTime.fromMillisecondsSinceEpoch(rawTime.toInt() * 1000, isUtc: true).toLocal()
          : DateTime.now();
      final marketState = meta['marketState']?.toString() ?? '';
      return BasketPrice(
        symbol: symbol,
        price: price,
        fetchedAt: fetchedAt,
        source: 'Yahoo Finance · $exchange (unofficial)',
        isDelayed: null,
      );
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
