import 'dart:async';

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  Future<void> refreshEntity(String id) async {}

  @override
  bool get supportsControls => !closed;
  @override
  Future<void> call(String id, String service, Json data) async {
    expect(id, 'light.desk');
    expect(service, 'toggle');
    calls++;
  }
}

void main() {
  testWidgets(
    'Android startup is opt-in and survives reopening the dashboard',
    (t) async {
      final client = TestClient();
      addTearDown(client.close);
      var enabled = false;
      var writes = 0;
      const channel = MethodChannel('dashboard/startup');
      final messenger = t.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setEnabled') {
          enabled = call.arguments as bool;
          writes++;
        } else {
          expect(call.method, 'getEnabled');
        }
        return enabled;
      });

      Future<void> reopen() async {
        await t.pumpWidget(
          MaterialApp(
            home: HomePage(
              key: UniqueKey(),
              client: client,
              dashboard: Dashboard('home', 'home', null),
              readOnly: true,
              logout: () => fail('Startup must not sign out'),
              reload: (_) async {},
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Dashboards'));
        await t.pumpAndSettle();
      }

      final item = find.widgetWithText(SwitchListTile, 'Open after restart');
      await reopen();
      expect(t.widget<SwitchListTile>(item).value, isFalse);
      expect(writes, 0);
      await t.tap(find.text('Open after restart'));
      await t.pumpAndSettle();
      expect(enabled, isTrue);
      await reopen();
      expect(t.widget<SwitchListTile>(item).value, isTrue);
      await t.tap(find.text('Open after restart'));
      await t.pumpAndSettle();
      expect(enabled, isFalse);
      expect(writes, 2);
    },
  );

  testWidgets('Startup waits for consent and Android special access', (
    t,
  ) async {
    final client = TestClient();
    addTearDown(client.close);
    const channel = MethodChannel('dashboard/startup');
    final messenger = t.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'requestAccess') return ++requests == 2;
      if (call.method == 'setEnabled') expect(call.arguments, isTrue);
      return false;
    });
    await t.pumpWidget(
      MaterialApp(
        home: HomePage(
          client: client,
          dashboard: Dashboard('home', 'home', null),
          readOnly: true,
          logout: () => fail('Startup must not sign out'),
          reload: (_) async {},
        ),
      ),
    );
    final item = find.widgetWithText(SwitchListTile, 'Open after restart');
    for (final choice in ['Cancel', 'Open settings', 'Open settings']) {
      await t.tap(find.byTooltip('Dashboards'));
      await t.pumpAndSettle();
      expect(t.widget<SwitchListTile>(item).value, isFalse);
      await t.tap(item);
      await t.pumpAndSettle();
      expect(find.textContaining('Display over other apps'), findsOneWidget);
      await t.tap(find.text(choice));
      await t.pumpAndSettle();
      if (choice == 'Cancel') expect(requests, 0);
    }
    expect(requests, 2);
    await t.tap(find.byTooltip('Dashboards'));
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(item).value, isTrue);
  });

  for (final menu in ['Show menu', 'Dashboards']) {
    testWidgets(
      '$menu offers Exit separately from Sign out on Android only',
      (t) async {
        final client = TestClient();
        addTearDown(client.close);
        var exits = 0;
        var logouts = 0;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'SystemNavigator.pop') exits++;
            return null;
          },
        );
        await t.pumpWidget(
          MaterialApp(
            home: HomePage(
              client: client,
              dashboard: Dashboard('home', 'home', null),
              readOnly: true,
              logout: () => logouts++,
              reload: (_) async {},
            ),
          ),
        );

        await t.tap(find.byTooltip(menu));
        await t.pumpAndSettle();
        expect(find.text('Open after restart'), findsNothing);
        final android = defaultTargetPlatform == TargetPlatform.android;
        if (android) {
          expect(
            t.getTopLeft(find.text('Exit')).dy,
            greaterThan(t.getTopLeft(find.text('Sign out')).dy),
          );
          await t.tap(find.text('Exit'));
          await t.pumpAndSettle();
          expect(exits, 1);
          expect(logouts, 0);
          await t.tap(find.byTooltip(menu));
          await t.pumpAndSettle();
        } else {
          expect(find.text('Exit'), findsNothing);
        }
        await t.tap(find.text('Sign out'));
        await t.pumpAndSettle();
        expect(logouts, 1);
        expect(exits, android ? 1 : 0);
      },
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  for (final dashboard in [
    Dashboard('home', 'home', null),
    Dashboard('kitchen', 'lovelace', {
      'views': [
        {'title': 'Kitchen', 'cards': []},
      ],
    }),
  ]) {
    testWidgets('pull to refresh short ${dashboard.path} dashboard', (t) async {
      final client = TestClient();
      addTearDown(client.close);
      final pending = Completer<void>();
      final requests = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: HomePage(
            client: client,
            dashboard: dashboard,
            readOnly: false,
            logout: () {},
            reload: (path) {
              requests.add(path);
              return pending.future;
            },
          ),
        ),
      );
      final view = find.byType(CustomScrollView);
      await t.drag(view, const Offset(0, 40));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      await t.drag(view, const Offset(0, 300));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(requests, [dashboard.path]);
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byTooltip('Refresh'), findsNothing);
      pending.complete();
      await t.pumpAndSettle();
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(client.calls, 0);
    });
  }

  testWidgets('picker skips only the unconfigured /lovelace panel', (t) async {
    final client = TestClient();
    addTearDown(() => client.close());
    final panel = <String, dynamic>{
      'url_path': 'lovelace',
      'component_name': 'lovelace',
      'show_in_sidebar': true,
      'title': null,
      'config': null,
    };
    client.panels['lovelace'] = panel;
    String? selection;
    await t.pumpWidget(
      MaterialApp(
        home: HomePage(
          client: client,
          dashboard: Dashboard('home', 'home', null),
          readOnly: false,
          logout: () {},
          reload: (path) async => selection = path,
        ),
      ),
    );

    await t.tap(find.byTooltip('Dashboards'));
    await t.pumpAndSettle();
    expect(find.text('lovelace'), findsNothing);
    await t.tap(find.widgetWithText(ListTile, 'Home'));
    await t.pumpAndSettle();

    panel['title'] = 'Lovelace';
    panel['config'] = {'mode': 'storage'};
    await t.tap(find.byTooltip('Dashboards'));
    await t.pumpAndSettle();
    await t.tap(find.text('Lovelace'));
    await t.pumpAndSettle();
    expect(selection, 'lovelace');
  });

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
            reload: (_) async {},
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
  testWidgets(
    'Areas opens rooms, respects light preferences and updates live',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 480);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final client = TestClient();
      addTearDown(() => client.close());
      client.panels['rooms'] = {
        'url_path': 'rooms',
        'title': 'Ruimtes',
        'component_name': 'lovelace',
      };
      client.registry = RegistryStore.from({
        'config/area_registry/list': [
          {
            'area_id': 'office',
            'name': 'Office',
            'temperature_entity_id': 'sensor.temp',
          },
          {'area_id': 'hall', 'name': 'Hall'},
        ],
        'config/device_registry/list': [
          {'id': 'desk', 'area_id': 'office'},
        ],
        'config/entity_registry/list_for_display': {
          'entities': [
            {'ei': 'light.desk', 'di': 'desk'},
            {'ei': 'light.ceiling', 'ai': 'office'},
            {'ei': 'light.led', 'ai': 'office'},
            {'ei': 'light.hidden', 'ai': 'office', 'hb': true},
            {'ei': 'light.hall', 'ai': 'hall'},
            {'ei': 'light.new', 'ai': 'office'},
            {'ei': 'sensor.temp', 'ai': 'office'},
          ],
        },
      });
      const off = {'s': 'off', 'lc': 1, 'c': 'x'};
      client.store.apply({
        'a': {
          'light.ceiling': off,
          'light.led': off,
          'light.hidden': off,
          'light.hall': off,
          'sensor.temp': {
            's': '21',
            'lc': 1,
            'c': 'x',
            'a': {'unit_of_measurement': '°C'},
          },
        },
      });
      final dashboard = Dashboard('rooms', 'lovelace', {
        'strategy': {
          'type': 'areas',
          'areas_options': {
            'office': {
              'groups_options': {
                'lights': {
                  'hidden': ['light.led'],
                  'order': [
                    'light.led',
                    'light.hall',
                    'light.hidden',
                    'light.ceiling',
                    'light.desk',
                  ],
                },
              },
            },
          },
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            client: client,
            dashboard: dashboard,
            readOnly: true,
            logout: () {},
            reload: (_) => fail('Room navigation should stay local'),
          ),
        ),
      );
      expect(find.text('Ruimtes'), findsOneWidget);
      expect(find.text('Hall'), findsOneWidget);
      expect(find.text('Reading lamp'), findsNothing);
      await tester.tap(find.text('Office'));
      await tester.pumpAndSettle();
      expect(find.text('Lights'), findsOneWidget);
      expect(find.text('21 °C'), findsOneWidget);
      expect(find.text('light.led'), findsNothing);
      expect(find.text('light.hall'), findsNothing);
      expect(find.text('light.hidden'), findsNothing);
      expect(find.byTooltip('Toggle Reading lamp'), findsNothing);
      expect(
        tester.getTopLeft(find.text('light.ceiling')).dy,
        lessThan(tester.getTopLeft(find.text('Reading lamp')).dy),
      );
      client.store.apply({
        'a': {'light.new': off},
      });
      await tester.pumpAndSettle();
      expect(find.text('light.new'), findsOneWidget);
      expect(find.text('light.led'), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Ruimtes'), findsOneWidget);
      expect(find.text('Hall'), findsOneWidget);
      expect(client.calls, 0);
    },
  );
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
          reload: (path) async => selected = path,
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
