import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basktiq/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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
}
