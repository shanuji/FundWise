import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:basktiq/market_data/yahoo_nse_price_provider.dart';
import 'package:basktiq/basket_models.dart';
import 'package:basktiq/market_data/market_price_provider.dart';

void main() {
  group('YahooNsePriceProvider', () {
    test('tries alternate Yahoo host when the first host throws', () async {
      final requestedHosts = <String>[];
      final client = MockClient((request) async {
        requestedHosts.add(request.url.host);
        if (request.url.host == 'query1.finance.yahoo.com') {
          throw http.ClientException('temporary connection failure');
        }
        return http.Response(
          '{"chart":{"result":[{"meta":{"regularMarketPrice":123.45,"regularMarketTime":1797552000}}],"error":null}}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final provider = YahooNsePriceProvider(client: client);

      final quotes = await provider.fetchQuotes(['INFY']);

      expect(requestedHosts, [
        'query1.finance.yahoo.com',
        'query2.finance.yahoo.com',
      ]);
      expect(quotes['INFY']!.price, 123.45);
      expect(quotes['INFY']!.source, 'Yahoo Finance · NSE (unofficial)');
      provider.close();
    });

    test('returns no quote when both Yahoo hosts fail', () async {
      final client = MockClient((request) async =>
          http.Response('unavailable', 503));
      final provider = YahooNsePriceProvider(client: client);

      expect(await provider.fetchQuotes(['INFY']), isEmpty);
      provider.close();
    });
  });

  group('ManualMarketPriceProvider', () {
    test('normalises symbols and ignores invalid overrides', () async {
      final fixed = DateTime.utc(2026, 12, 17);
      final provider = ManualMarketPriceProvider(
        {' infy ': 1500, 'BAD': 0, 'INVALID SYMBOL': 99},
        clock: () => fixed,
      );
      final quotes = await provider.fetchQuotes(['INFY', 'bad', 'TCS']);
      expect(quotes.keys, ['INFY']);
      expect(quotes['INFY']!.price, 1500);
      expect(quotes['INFY']!.source, 'Manual override');
      expect(quotes['INFY']!.fetchedAt, fixed);
    });

    test('manual prices take priority and remaining symbols use fallback', () async {
      final provider = PriorityMarketPriceProvider([
        ManualMarketPriceProvider({'INFY': 1510}),
        _FakeProvider({
          'INFY': _quote('INFY', 1490, 'Public feed'),
          'TCS': _quote('TCS', 3500, 'Public feed'),
        }),
      ]);
      final quotes = await provider.fetchQuotes(['INFY', 'TCS']);
      expect(quotes['INFY']!.price, 1510);
      expect(quotes['INFY']!.source, 'Manual override');
      expect(quotes['TCS']!.price, 3500);
    });

    test('persisted manual override survives refresh and falls back when cleared', () async {
      SharedPreferences.setMockInitialValues({});
      final fallback = _FakeProvider({
        'INFY': _quote('INFY', 1490, 'Public feed'),
        'TCS': _quote('TCS', 3500, 'Public feed'),
      });
      final provider = PersistedManualPriceProvider(fallback: fallback);
      await PersistedManualPriceProvider.saveOverride(' infy ', 1525.50);

      final first = await provider.fetchQuotes(['INFY', 'TCS']);
      expect(first['INFY']!.price, 1525.50);
      expect(first['INFY']!.source, 'Manual override');
      expect(first['TCS']!.price, 3500);

      final secondProvider = PersistedManualPriceProvider(fallback: fallback);
      final afterRecreation = await secondProvider.fetchQuotes(['INFY']);
      expect(afterRecreation['INFY']!.price, 1525.50);

      await PersistedManualPriceProvider.removeOverride('INFY');
      final afterClear = await secondProvider.fetchQuotes(['INFY']);
      expect(afterClear['INFY']!.price, 1490);
      expect(afterClear['INFY']!.source, 'Public feed');
    });

    test('rejects invalid persisted manual prices', () async {
      SharedPreferences.setMockInitialValues({});
      await expectLater(
        PersistedManualPriceProvider.saveOverride('INFY', 0),
        throwsArgumentError,
      );
      expect(await PersistedManualPriceProvider.loadOverrides(), isEmpty);
    });

    test('ignores corrupt or invalid values in saved manual-price preferences', () async {
      SharedPreferences.setMockInitialValues({
        PersistedManualPriceProvider.preferenceKey:
            '{"INFY":"broken","TCS":-10,"INVALID SYMBOL":20,"WIPRO":450}',
      });
      expect(
        await PersistedManualPriceProvider.loadOverrides(),
        {'WIPRO': 450.0},
      );
      await PersistedManualPriceProvider.saveOverride('INFY', 1500);
      expect(
        await PersistedManualPriceProvider.loadOverrides(),
        {'WIPRO': 450.0, 'INFY': 1500.0},
      );
    });

    test('continues to the next quote provider when one provider throws', () async {
      final provider = PriorityMarketPriceProvider([
        _ThrowingProvider(),
        _FakeProvider({'INFY': _quote('INFY', 1500, 'Backup feed')}),
      ]);
      final quotes = await provider.fetchQuotes(['INFY']);
      expect(quotes['INFY']!.price, 1500);
      expect(quotes['INFY']!.source, 'Backup feed');
    });

    test('returns persisted manual overrides when the online fallback throws', () async {
      SharedPreferences.setMockInitialValues({});
      await PersistedManualPriceProvider.saveOverride('INFY', 1525);
      final provider = PersistedManualPriceProvider(fallback: _ThrowingProvider());
      final quotes = await provider.fetchQuotes(['INFY', 'TCS']);
      expect(quotes['INFY']!.price, 1525);
      expect(quotes['INFY']!.source, 'Manual override');
      expect(quotes.containsKey('TCS'), isFalse);
    });

    test('invalid fallback quote is ignored', () async {
      final provider = PriorityMarketPriceProvider([
        _FakeProvider({'INFY': _quote('INFY', double.nan, 'Bad feed')}),
      ]);
      expect(await provider.fetchQuotes(['INFY']), isEmpty);
    });
  });
}

BasketPrice _quote(String symbol, double price, String source) => BasketPrice(
  symbol: symbol,
  price: price,
  fetchedAt: DateTime.utc(2026, 12, 17),
  source: source,
);

class _FakeProvider implements MarketPriceProvider {
  final Map<String, BasketPrice> quotes;
  _FakeProvider(this.quotes);

  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async =>
      {for (final symbol in symbols) if (quotes.containsKey(symbol)) symbol: quotes[symbol]!};

  @override
  void close() {}
}

class _ThrowingProvider implements MarketPriceProvider {
  @override
  Future<Map<String, BasketPrice>> fetchQuotes(List<String> symbols) async {
    throw StateError('simulated provider outage');
  }

  @override
  void close() {}
}
