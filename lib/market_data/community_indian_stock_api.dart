import 'dart:convert';

import 'package:http/http.dart' as http;

import '../basket_models.dart';

abstract interface class StockPriceProvider {
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols);
  Future<List<Map<String, String>>> searchStocks(String query);
}

/// Adapter for the community Indian Stock Market API.
///
/// The project must be deployed to a trusted HTTPS host before use. This
/// client deliberately requires an explicit base URL: a GitHub repository is
/// source code, not a hosted quote endpoint. Quote freshness is not assumed;
/// the provider timestamp is retained and shown to the user.
class CommunityIndianStockApi implements StockPriceProvider {
  final Uri baseUri;
  final http.Client _client;
  final Duration timeout;

  CommunityIndianStockApi({
    required String baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
  })  : baseUri = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
        _client = client ?? http.Client() {
    if (baseUri.scheme != 'https' && baseUri.host != 'localhost') {
      throw ArgumentError('The market-data API must use HTTPS.');
    }
  }

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    final cleaned = symbols
        .map((symbol) => symbol.trim().toUpperCase())
        .where((symbol) => symbol.isNotEmpty)
        .toSet()
        .toList();
    if (cleaned.isEmpty) return {};

    final output = <String, BasketPrice>{};
    // Keep requests bounded; the API accepts comma-separated NSE/BSE symbols.
    for (var start = 0; start < cleaned.length; start += 40) {
      final batch = cleaned.skip(start).take(40).toList();
      final uri = baseUri.resolve('stock/list').replace(queryParameters: {
        'symbols': batch.join(','),
        'res': 'num',
      });
      final response = await _client.get(uri).timeout(timeout);
      if (response.statusCode != 200) {
        throw Exception('Market-data request failed (HTTP ${response.statusCode}).');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> ||
          decoded['status'] != 'success' ||
          decoded['stocks'] is! List) {
        throw const FormatException('Unexpected market-data response.');
      }

      final responseTimestamp = DateTime.tryParse(
        decoded['timestamp']?.toString() ?? '',
      );
      for (final raw in decoded['stocks'] as List) {
        if (raw is! Map) continue;
        final symbol = raw['symbol']?.toString().toUpperCase();
        final rawPrice = raw['last_price'];
        final price = rawPrice is num
            ? rawPrice.toDouble()
            : double.tryParse(rawPrice?.toString() ?? '');
        if (symbol == null || price == null || !price.isFinite || price <= 0) {
          continue;
        }
        final rowTimestamp = DateTime.tryParse(
          raw['timestamp']?.toString() ?? '',
        );
        output[symbol] = BasketPrice(
          symbol: symbol,
          price: price,
          fetchedAt: rowTimestamp ?? responseTimestamp ?? DateTime.now(),
          source: 'Community Indian Stock API (Yahoo Finance)',
        );
      }
    }
    return output;
  }

  @override
  Future<List<Map<String, String>>> searchStocks(String query) async {
    final cleaned = query.trim();
    if (cleaned.isEmpty) return [];
    final uri = baseUri.resolve('search').replace(
      queryParameters: {'q': cleaned},
    );
    final response = await _client.get(uri).timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('Stock search failed (HTTP ${response.statusCode}).');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> ||
        decoded['status'] != 'success' ||
        decoded['results'] is! List) {
      return [];
    }
    return (decoded['results'] as List)
        .whereType<Map>()
        .map((row) => {
              'symbol': row['symbol']?.toString() ?? '',
              'name': row['name']?.toString() ??
                  row['company_name']?.toString() ??
                  '',
            })
        .where((row) => row['symbol']!.isNotEmpty)
        .toList();
  }

  void close() => _client.close();
}
