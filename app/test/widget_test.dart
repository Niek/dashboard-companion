import 'package:dashboard_companion/main.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final size in [
    const Size(480, 480),
    const Size(320, 320),
    const Size(393, 817),
  ]) {
    testWidgets('session and replay fit $size', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const CompanionApp());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'http://192.168.1.10:8123',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'http://192.168.1.11:8123',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await tester.ensureVisible(find.text('2,000 entities'));
      await tester.tap(find.text('2,000 entities'));
      await tester.pumpAndSettle();
      expect(find.text('2000 entities'), findsOneWidget);
      await tester.tap(find.text('Run scroll test'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
    });
  }
}
