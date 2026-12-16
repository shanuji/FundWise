import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basktiq/main.dart';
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

  testWidgets('settings shows local storage and connection status', (tester) async {
    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('App status, data and connectivity'), findsOneWidget);
    expect(find.text('BasktIQ server sync'), findsOneWidget);
    expect(find.text('Not configured'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Test market-data connection'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Test market-data connection'), findsOneWidget);
  });

  testWidgets('BasktIQ overview renders the basket-building workflow', (tester) async {
    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();

    expect(find.text('Dashboard'), findsNWidgets(2));
    expect(find.text('Your portfolio at a glance'), findsOneWidget);
    expect(find.text('TOTAL PORTFOLIO'), findsOneWidget);
    expect(find.text('Build basket'), findsOneWidget);
  });
}
