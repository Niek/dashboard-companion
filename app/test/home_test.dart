import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class TestClient extends HaClient {
  TestClient() {
    registry = RegistryStore.from({
      'config/entity_registry/list_for_display': {'entities': []},
    });
    store.apply({
      'a': {
        'light.desk': {
          's': 'off',
          'lc': 1,
          'c': 'x',
          'a': {'friendly_name': 'Reading lamp'},
        },
        'sensor.other': {'s': 'on', 'lc': 1, 'c': 'x'},
      },
    }, snapshot: true);
    panels = {
      'home': {'url_path': 'home', 'component_name': 'home'},
    };
  }
  int calls = 0;
  @override
  bool get canWrite => !closed;
  @override
  Future<void> call(String id, String service, Json data) async {
    expect(id, 'light.desk');
    expect(service, 'toggle');
    calls++;
  }
}

void main() {
  for (final size in [
    const Size(320, 320),
    const Size(480, 480),
    const Size(393, 817),
    const Size(480, 960),
  ]) {
    testWidgets('Home gestures, rows and open sheet on disconnect at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = TestClient();
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            client: client,
            dashboard: Dashboard('home', 'home', null),
            readOnly: false,
            logout: () {},
            reload: (_) {},
          ),
        ),
      );
      await tester.tap(find.byTooltip('Toggle Reading lamp'));
      await tester.pumpAndSettle();
      expect(client.calls, 1);
      expect(find.text('Power'), findsNothing);
      await tester.tap(find.byTooltip('Show entities'));
      await tester.pumpAndSettle();
      expect(find.byType(Switch), findsOneWidget);
      await tester.tap(find.text('Reading lamp'));
      await tester.pumpAndSettle();
      expect(find.text('Power'), findsOneWidget);
      client.close();
      await tester.pumpAndSettle();
      expect(find.text('Power'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(client.calls, 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('fallback sheet is read-only and follows off-card dependencies', (
    tester,
  ) async {
    final client = TestClient();
    final revision = ValueNotifier(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityCard(
            spec: CardSpec(
              'light.desk',
              options: {
                'type': 'custom:test',
                'visibility': [
                  {
                    'condition': 'state',
                    'entity': 'sensor.other',
                    'state': 'on',
                  },
                ],
              },
            ),
            actions: ActionRunner(client, readOnly: false),
            revision: revision,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Reading lamp'));
    await tester.pumpAndSettle();
    expect(find.text('Read-only'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    client.store.apply({
      'r': ['sensor.other'],
    });
    await tester.pumpAndSettle();
    expect(find.text('Reading lamp'), findsNothing);
    expect(find.text('Entity unavailable.'), findsOneWidget);
    expect(client.calls, 0);
    client.close();
  });
  testWidgets('unsupported dashboard requires explicit Home selection', (
    tester,
  ) async {
    final client = TestClient();
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          client: client,
          dashboard: Dashboard('lovelace', 'lovelace', {
            'strategy': {'type': 'map'},
          }),
          readOnly: false,
          logout: () {},
          reload: (path) => selected = path,
        ),
      ),
    );
    expect(find.text('Reading lamp'), findsNothing);
    expect(selected, isNull);
    await tester.tap(find.text('Open native Home'));
    expect(selected, 'home');
    client.close();
  });
}
