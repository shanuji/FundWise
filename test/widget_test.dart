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

  testWidgets('BasktIQ overview renders the basket-building workflow', (tester) async {
    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();

    expect(find.text('Dashboard'), findsNWidgets(2));
    expect(find.text('Your portfolio at a glance'), findsOneWidget);
    expect(find.text('TOTAL PORTFOLIO'), findsOneWidget);
    expect(find.text('SHARED CASH WALLET'), findsOneWidget);
    expect(find.text('Deposit'), findsOneWidget);
    expect(find.text('Withdraw'), findsOneWidget);
    expect(find.text('Build basket'), findsOneWidget);
  });
}
