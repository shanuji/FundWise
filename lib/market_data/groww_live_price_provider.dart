import 'dart:convert';
import 'package:http/http.dart' as http;
import '../basket_models.dart';

/// Groww official NSE cash-market LTP endpoint. Requires an active Groww
/// Trading API subscription and a daily access token.
class GrowwLivePriceProvider {
  static const _endpoint = 'https://api.groww.in/v1/live-data/ltp';
  final http.Client _client;
  final Duration timeout;

  GrowwLivePriceProvider({http.Client? client, this.timeout = const Duration(seconds: 12)})
      : _client = client ?? http.Client();

  Future<Map<String, BasketPrice>> fetchNseLtp({
    required String accessToken,
    required List<String> symbols,
  }) async {
    final cleaned = symbols.map((s) => s.trim().toUpperCase())
        .where((s) => RegExp(r'^[A-Z0-9&_-]+$').hasMatch(s)).toSet().toList();
    if (cleaned.isEmpty) return {};
    if (accessToken.trim().isEmpty) throw const GrowwPriceException('Add your Groww API access token first.');
    final output = <String, BasketPrice>{};
    for (var start = 0; start < cleaned.length; start += 50) {
      final batch = cleaned.skip(start).take(50).toList();
      final uri = Uri.parse(_endpoint).replace(queryParameters: {
        'segment': 'CASH',
        'exchange_symbols': batch.map((s) => 'NSE_$s').join(','),
      });
      final response = await _client.get(uri, headers: {
        'Accept': 'application/json',
        'Authorization': 'Bearer ${accessToken.trim()}',
        'X-API-VERSION': '1.0',
      }).timeout(timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const GrowwPriceException('Groww token expired or not authorised. Generate a fresh access token in Groww and update it here.');
      }
      if (response.statusCode == 429) throw const GrowwPriceException('Groww rate limit reached. Wait before refreshing again.');
      if (response.statusCode != 200) throw GrowwPriceException('Groww quote request failed (HTTP ${response.statusCode}).');
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['status'] != 'SUCCESS' || decoded['payload'] is! Map) {
        final error = decoded is Map ? decoded['error'] : null;
        final message = error is Map ? error['message']?.toString() : null;
        throw GrowwPriceException(message ?? 'Groww returned an unexpected quote response.');
      }
      final fetchedAt = DateTime.now();
      final payload = Map<String, dynamic>.from(decoded['payload'] as Map);
      for (final entry in payload.entries) {
        final key = entry.key.toUpperCase();
        if (!key.startsWith('NSE_')) continue;
        final symbol = key.substring(4);
        final raw = entry.value;
        final price = raw is num ? raw.toDouble() : double.tryParse(raw.toString());
        if (price == null || !price.isFinite || price <= 0) continue;
        output[symbol] = BasketPrice(symbol: symbol, price: price, fetchedAt: fetchedAt, source: 'Groww LTP', isDelayed: false);
      }
    }
    return output;
  }

  void close() => _client.close();
}

class GrowwPriceException implements Exception {
  final String message;
  const GrowwPriceException(this.message);
  @override
  String toString() => message;
}
