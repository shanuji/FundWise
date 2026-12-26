import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basktiq/main.dart';
import 'package:basktiq/basket_builder_page.dart';
import 'package:basktiq/market_data/market_price_provider.dart';
import 'package:basktiq/portfolio_holdings_page.dart';
import 'package:basktiq/nse_symbol_lookup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('company typeahead suggests and resolves common NSE names', () {
    final suggestions = NseSymbolLookup.suggestLocal('ashok');
    expect(suggestions, contains('Ashok Leyland Limited'));
    expect(NseSymbolLookup.knownSymbol('Ashok Leyland Ltd'), 'ASHOKLEY');
    expect(NseSymbolLookup.knownSymbol('Gland Pharma Ltd'), 'GLAND');
  });

  testWidgets('BasktIQ overview renders the basket-building workflow', (tester) async {
    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();

    expect(find.text('BasktIQ'), findsOneWidget);
    expect(find.text('Build smarter stock baskets'), findsOneWidget);
    expect(find.text('Create a basket'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Build basket'), findsOneWidget);
  });

  testWidgets('Portfolio tab exposes the tradebook import workflow', (tester) async {
    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Portfolio'));
    await tester.pumpAndSettle();

    expect(find.text('Portfolio holdings'), findsOneWidget);
    expect(find.text('Import your executed trades'), findsOneWidget);
    expect(find.text('Import tradebook CSV / Excel'), findsOneWidget);
    expect(find.text('Backup data'), findsOneWidget);
    expect(find.text('Restore backup'), findsOneWidget);
  });
  testWidgets('can save an empty basket draft for later tradebook allocation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BasketBuilderPage(priceProvider: ManualMarketPriceProvider({})),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Save empty basket'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save empty basket'), 180, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Save empty basket'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Saved baskets'), 180, scrollable: find.byType(Scrollable).first);

    expect(find.text('Saved baskets'), findsOneWidget);
    expect(find.text('My new basket'), findsWidgets);
    expect(find.text('Basket saved on this device.'), findsOneWidget);
  });

  testWidgets('allocation dialog pre-fills the full unallocated broker holding', (tester) async {
    SharedPreferences.setMockInitialValues({
      'basktiq_portfolio_holdings_v1': '[{"symbol":"NEOGEN","isin":"INE0XXX","quantity":3,"averageCost":100,"costValue":300,"realisedPnl":0}]',
      'basktiq_saved_target_baskets': '[{"id":"teji","name":"Teji Mandi","lines":[]}]',
      'basktiq_portfolio_allocations_v1': '{}',
    });
    await tester.pumpWidget(MaterialApp(
      home: PortfolioHoldingsPage(priceProvider: ManualMarketPriceProvider({})),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Allocate'), 180, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Allocate'));
    await tester.pumpAndSettle();

    expect(find.text('Allocate NEOGEN'), findsOneWidget);
    final quantityField = tester.widget<TextFormField>(find.byType(TextFormField).first);
    expect(quantityField.controller?.text, '3');
  });

  testWidgets('saving an opened draft updates it instead of creating a duplicate', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BasketBuilderPage(priceProvider: ManualMarketPriceProvider({})),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Save empty basket'));
    await tester.tap(find.text('Save empty basket'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final before = (jsonDecode(prefs.getString('basktiq_saved_target_baskets')!) as List)
        .cast<Map>();
    expect(before, hasLength(1));
    final originalId = before.single['id'];

    await tester.scrollUntilVisible(find.text('My new basket').last, 180, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('My new basket').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Basket name'), 'Tradebook imports');
    await tester.ensureVisible(find.text('Save empty basket'));
    await tester.tap(find.text('Save empty basket'));
    await tester.pumpAndSettle();

    final after = (jsonDecode(prefs.getString('basktiq_saved_target_baskets')!) as List)
        .cast<Map>();
    expect(after, hasLength(1));
    expect(after.single['id'], originalId);
    expect(after.single['name'], 'Tradebook imports');
  });

}
