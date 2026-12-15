import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:basktiq/market_data/yahoo_nse_price_provider.dart';

void main() {
  test('maps NSE and BSE symbols to separate Yahoo tickers', () {
    expect(YahooNsePriceProvider.yahooTickerFor('NSE', 'RELIANCE'), 'RELIANCE.NS');
    expect(YahooNsePriceProvider.yahooTickerFor('BSE', '500325'), '500325.BO');
    expect(YahooNsePriceProvider.yahooTickerFor('NFO', 'NIFTY'), isNull);
  });

  test('rejects a price when Yahoo omits the source market timestamp', () async {
    final client = MockClient((request) async => http.Response(
      jsonEncode({
        'chart': {
          'result': [
            {'meta': {'regularMarketPrice': 123.45}}
          ],
          'error': null,
        }
      }),
      200,
    ));
    final provider = YahooNsePriceProvider(client: client);
    final quotes = await provider.fetchQuotes(['ABC']);
    expect(quotes, isEmpty);
    provider.close();
  });

  test('retains the source market timestamp for a valid quote', () async {
    final sourceTime = DateTime.utc(2026, 12, 14, 10, 30).millisecondsSinceEpoch ~/ 1000;
    final client = MockClient((request) async => http.Response(
      jsonEncode({
        'chart': {
          'result': [
            {
              'meta': {
                'regularMarketPrice': 123.45,
                'regularMarketTime': sourceTime,
              }
            }
          ],
          'error': null,
        }
      }),
      200,
    ));
    final provider = YahooNsePriceProvider(client: client);
    final quotes = await provider.fetchQuotes(['ABC']);
    expect(quotes['ABC']?.price, 123.45);
    expect(
      quotes['ABC']?.fetchedAt.toUtc(),
      DateTime.fromMillisecondsSinceEpoch(sourceTime * 1000, isUtc: true),
    );
    provider.close();
  });

  test('rejects non-positive market prices', () async {
    final client = MockClient((request) async => http.Response(
      jsonEncode({
        'chart': {
          'result': [
            {
              'meta': {
                'regularMarketPrice': 0,
                'regularMarketTime': 1797244200,
              }
            }
          ],
          'error': null,
        }
      }),
      200,
    ));
    final provider = YahooNsePriceProvider(client: client);
    expect(await provider.fetchQuotes(['ABC']), isEmpty);
    provider.close();
  });
}
