import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:basktiq/market_data/yahoo_nse_price_provider.dart';

void main() {
  test('maps NSE and BSE symbols to separate Yahoo tickers', () {
    expect(YahooNsePriceProvider.yahooTickerFor('NSE', 'reliance'),
        'RELIANCE.NS');
    expect(YahooNsePriceProvider.yahooTickerFor('BSE', 'reliance'),
        'RELIANCE.BO');
    expect(YahooNsePriceProvider.yahooTickerFor('MCX', 'RELIANCE'), isNull);
    expect(YahooNsePriceProvider.yahooTickerFor('NSE', 'BAD SYMBOL'), isNull);
  });

  test('fetches same-named NSE and BSE securities into separate quote keys',
      () async {
    final requestedPaths = <String>[];
    final client = MockClient((request) async {
      requestedPaths.add(request.url.path);
      return http.Response(
        jsonEncode({
          'chart': {
            'result': [
              {
                'meta': {
                  'regularMarketPrice': 123.45,
                  'regularMarketTime': 1796900000,
                },
              },
            ],
            'error': null,
          },
        }),
        200,
      );
    });
    final provider = YahooNsePriceProvider(client: client);
    try {
      final quotes = await provider.fetchQuotesByExchange({
        'NSE': ['ABC'],
        'BSE': ['ABC'],
      });

      expect(quotes.keys, containsAll(['NSE::ABC', 'BSE::ABC']));
      expect(requestedPaths, contains('/v8/finance/chart/ABC.NS'));
      expect(requestedPaths, contains('/v8/finance/chart/ABC.BO'));
      expect(quotes['NSE::ABC']!.source, contains('NSE'));
      expect(quotes['BSE::ABC']!.source, contains('BSE'));
    } finally {
      provider.close();
    }
  });
}
