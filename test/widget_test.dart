import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basktiq/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('BasktIQ overview renders the basket-building workflow', (tester) async {
    await tester.view.setPhysicalSize(const Size(1080, 1920));
    await tester.view.setDevicePixelRatio(1);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const BasktIQApp());
    await tester.pumpAndSettle();

    expect(find.text('BasktIQ'), findsOneWidget);
    expect(find.text('Build smarter stock baskets'), findsOneWidget);
    expect(find.text('Create a basket'), findsOneWidget);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    expect(find.text('Import a basket'), findsOneWidget);
    expect(find.text('Review the stocks'), findsOneWidget);
    expect(find.text('Calculate quantities'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Build basket'), findsOneWidget);
  });
}
