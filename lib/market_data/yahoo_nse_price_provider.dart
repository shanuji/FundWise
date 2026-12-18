import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../basket_models.dart';
import 'market_price_provider.dart';

/// No-key NSE quote adapter using Yahoo Finance's publicly accessible chart
/// endpoint. This is unofficial, may be delayed/rate-limited, and is not an
/// exchange-licensed feed. Quotes are always timestamped and source-labelled.
class YahooNsePriceProvider implements MarketPriceProvider {
  final http.Client _client;
  final Duration timeout;

  YahooNsePriceProvider({http.Client? client, this.timeout = const Duration(seconds: 10)})
      : _client = client ?? http.Client();

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final unique = symbols.map((s) => s.trim().toUpperCase())
        .where((s) => RegExp(r'^[A-Z0-9&_-]+$').hasMatch(s)).toSet().toList();
    final output = <String, BasketPrice>{};
    // Small concurrency keeps the no-key endpoint from being hammered.
    for (var start = 0; start < unique.length; start += 5) {
      final batch = unique.skip(start).take(5).toList();
      final results = await Future.wait(batch.map(_fetchOne));
      for (final quote in results) {
        if (quote != null) output[quote.symbol] = quote;
      }
    }
    return output;
  }

  Future<BasketPrice?> _fetchOne(String symbol) async {
    try {
      http.Response? response;
      for (final host in const ['query1.finance.yahoo.com', 'query2.finance.yahoo.com']) {
        final uri = Uri.https(host, '/v8/finance/chart/$symbol.NS', {
          'range': '1d',
          'interval': '1m',
          'includePrePost': 'false',
        });
        try {
          final candidate = await _client.get(uri, headers: const {
            'Accept': 'application/json',
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
          }).timeout(timeout);
          if (candidate.statusCode == 200) {
            response = candidate;
            break;
          }
        } catch (_) {
          // A transient failure on one Yahoo host should not prevent trying
          // the alternate host for the same symbol.
          continue;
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
      return BasketPrice(
        symbol: symbol,
        price: price,
        fetchedAt: fetchedAt,
        source: 'Yahoo Finance · NSE (unofficial)',
        isDelayed: null,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void close() => _client.close();
}
