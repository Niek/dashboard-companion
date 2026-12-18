import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:dashboard_companion/ui/login.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_test.dart' show TestClient;
import 'markdown_test.dart' show recordLinkLaunches;

const links = {
  'Privacy policy':
      'https://github.com/Niek/dashboard-companion/blob/main/PRIVACY.md',
  'Support': 'https://github.com/Niek/dashboard-companion/blob/main/SUPPORT.md',
};

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final home in [false, true]) {
    testWidgets(
      'Open privacy and support from ${home ? "a read-only dashboard" : "sign-in"}',
      (t) async {
        final opened = recordLinkLaunches(t);
        final client = TestClient();
        addTearDown(client.close);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = home
            ? const Size(480, 480)
            : const Size(360, 640);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.pumpWidget(
          MaterialApp(
            home: home
                ? HomePage(
                    client: client,
                    dashboard: Dashboard('home', 'home', null),
                    readOnly: true,
                    logout: () => fail('Unexpected logout'),
                    reload: (_) async => fail('Unexpected refresh'),
                  )
                : const Login(),
          ),
        );
        await t.pumpAndSettle();
        for (final label in links.keys) {
          if (home) {
            await t.tap(find.byTooltip('Show menu'));
            await t.pumpAndSettle();
          }
          await t.ensureVisible(find.text(label));
          await t.pumpAndSettle();
          await t.tap(find.text(label));
          await t.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
        }
        expect(opened, links.values.toList());
      },
    );
  }

  testWidgets('A panel without a browser shows the support address', (t) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => false,
    );
    await t.pumpWidget(const MaterialApp(home: Login()));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Support'));
    await t.tap(find.text('Support'));
    await t.pumpAndSettle();
    expect(
      t.widget<SelectableText>(find.byType(SelectableText)).data,
      contains(links['Support']),
    );
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
