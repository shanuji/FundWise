import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/basket_models.dart';
import 'package:basktiq/market_data/market_price_provider.dart';

void main() {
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
