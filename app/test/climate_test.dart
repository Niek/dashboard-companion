import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'auto_entities_test.dart' show dashboard;
import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, state;

const ac = 'climate.workshop';
const dryer = 'humidifier.bath';
const temperature = {
  'supported_features': 937,
  'hvac_modes': ['off', 'auto', 'cool', 'dry', 'heat', 'fan_only'],
  'temperature_unit': '°C',
  'temperature': 20.0,
  'current_temperature': 11.2,
  'min_temp': 16.0,
  'max_temp': 30.0,
  'target_temp_step': .5,
};
const humidity = {
  'device_class': 'dehumidifier',
  'humidity': 50,
  'current_humidity': 57,
  'min_humidity': 30.0,
  'max_humidity': 80.0,
  'target_humidity_step': 5.0,
};
const acTile = {
  'type': 'tile',
  'entity': ac,
  'state_content': ['state', 'current_temperature'],
  'features': [
    {'type': 'target-temperature', 'style': 'buttons'},
    {'type': 'climate-hvac-modes', 'style': 'dropdown'},
  ],
};
const dryerTile = {
  'type': 'tile',
  'entity': dryer,
  'state_content': ['state', 'current_humidity'],
  'icon_tap_action': {'action': 'toggle'},
  'features': [
    {'type': 'target-humidity', 'style': 'buttons'},
  ],
};

class _Client extends TestClient {
  _Client() {
    store.apply({
      'a': {
        ac: state('off', 'Workshop', temperature),
        dryer: state('on', 'Dryer', humidity),
      },
    });
  }
  final sent = <(String, String, Json)>[];
  @override
  Future<void> call(String id, String service, Json data) async {
    sent.add((id, service, data));
  }

  void update(String id, String mode, Json attrs) {
    store.apply({
      'c': {
        id: {
          '+': {'s': mode, 'a': attrs},
        },
      },
    });
  }
}

void main() {
  test(
    'target and power commands require current capabilities and exact data',
    () {
      bool allows(
        String service,
        Json data, {
        String mode = 'off',
        Json attrs = const {},
        String id = ac,
      }) => allowedService(
        id,
        Entity.decode(
          state(mode, 'Unit', {
            ...(id == ac ? temperature : humidity),
            ...attrs,
          }),
        ),
        service,
        data,
      );
      expect(allows('set_temperature', {'temperature': 20.5}), isTrue);
      expect(allows('toggle', {}), isTrue);
      expect(allows('toggle', {}, attrs: {'supported_features': 1}), isFalse);
      for (final value in [
        15.5,
        30.5,
        20.25,
        '20',
        double.nan,
        double.infinity,
      ]) {
        expect(allows('set_temperature', {'temperature': value}), isFalse);
      }
      for (final attrs in [
        {'supported_features': 2},
        {'target_temp_step': 0},
        {'max_temp': null},
        {'temperature': null},
        {'min_temp': double.nan},
      ]) {
        expect(
          allows('set_temperature', {'temperature': 21}, attrs: attrs),
          isFalse,
        );
      }
      for (final mode in ['unknown', 'unavailable']) {
        expect(
          allows('set_hvac_mode', {'hvac_mode': 'heat'}, mode: mode),
          isFalse,
        );
        expect(allows('toggle', {}, mode: mode), isFalse);
        expect(
          allows('set_humidity', {'humidity': 50}, mode: mode, id: dryer),
          isFalse,
        );
      }
      expect(allows('set_hvac_mode', {'hvac_mode': 'heat_cool'}), isFalse);
      expect(
        allows('set_hvac_mode', {'hvac_mode': 'heat', 'entity_id': 'all'}),
        isFalse,
      );
      expect(
        allows('set_temperature', {'temperature': 21, 'hvac_mode': 'auto'}),
        isFalse,
      );
      expect(allows('set_humidity', {'humidity': 51}, id: dryer), isFalse);
      expect(allows('set_humidity', {'humidity': 55}, id: ac), isFalse);
      expect(
        allows('set_temperature', {'temperature': 20}, id: dryer),
        isFalse,
      );
      for (final tile in [acTile, dryerTile]) {
        expect(
          CardNormalizer().normalize(tile, 'test').support,
          Support.supported,
        );
      }
      expect(
        CardNormalizer().normalize({
          'type': 'thermostat',
          'entity': dryer,
        }, 'test').kind,
        'placeholder',
      );
    },
  );

  testWidgets(
    'AC tile adjusts by half a degree, follows state and switches modes',
    (t) async {
      final client = _Client();
      await mount(t, client, dashboard(acTile));
      expect(find.text('Off · 11.2°C'), findsOneWidget);
      expect(find.text('20°C'), findsOneWidget);
      await t.tap(find.byTooltip('Increase target temperature'));
      await t.pumpAndSettle();
      expect(client.sent.single.$1, ac);
      expect(client.sent.single.$2, 'set_temperature');
      expect(client.sent.single.$3, {'temperature': 20.5});
      client.update(ac, 'off', {'temperature': 20.5});
      await t.pumpAndSettle();
      expect(find.text('20.5°C'), findsOneWidget);
      for (final mode in ['Heat', 'Off']) {
        await t.tap(find.byType(DropdownButton<String>));
        await t.pumpAndSettle();
        await t.tap(find.text(mode).last);
        await t.pumpAndSettle();
        expect(client.sent.last.$2, 'set_hvac_mode');
        expect(client.sent.last.$3, {'hvac_mode': mode.toLowerCase()});
        client.update(ac, mode.toLowerCase(), {'temperature': 30});
        await t.pumpAndSettle();
      }
      await t.tap(find.byTooltip('Increase target temperature'));
      await t.pumpAndSettle();
      expect(client.sent, hasLength(3));
      await t.tap(find.byTooltip('Toggle Workshop'));
      await t.pumpAndSettle();
      expect(client.sent.last.$2, 'toggle');
      client.update(ac, 'unavailable', {});
      await t.pumpAndSettle();
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.byTooltip('Increase target temperature'), findsNothing);
      expect(find.byTooltip('Toggle Workshop'), findsNothing);
    },
  );

  testWidgets('dehumidifier uses the device step and icon power action', (
    t,
  ) async {
    final client = _Client();
    await mount(t, client, dashboard(dryerTile));
    expect(find.text('On · 57%'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    await t.tap(find.byTooltip('Decrease target humidity'));
    await t.pumpAndSettle();
    expect(client.sent.single.$1, dryer);
    expect(client.sent.single.$2, 'set_humidity');
    expect(client.sent.single.$3, {'humidity': 45});
    await t.tap(find.byTooltip('Toggle Dryer'));
    await t.pumpAndSettle();
    expect(client.sent.last.$2, 'toggle');
    expect(client.sent.last.$3, isEmpty);
  });

  testWidgets(
    'numeric humidity strings produce integer targets and respect new limits',
    (t) async {
      final client = _Client();
      client.update(dryer, 'on', {'humidity': '50', 'current_humidity': '58'});
      await mount(
        t,
        client,
        dashboard({
          ...dryerTile,
          'features': [
            {'type': 'target-humidity', 'style': 'slider'},
          ],
        }),
      );
      expect(find.text('On · 58%'), findsOneWidget);
      final slider = t.widget<Slider>(find.byType(Slider));
      slider.onChangeEnd!(54.3);
      await t.pumpAndSettle();
      expect(client.sent.single.$3, {'humidity': 55});
      expect(client.sent.single.$3['humidity'], isA<int>());
      client.update(dryer, 'on', {'max_humidity': 55});
      slider.onChangeEnd!(65);
      await t.pumpAndSettle();
      expect(client.sent, hasLength(1));
      client.update(dryer, 'on', {'humidity': 'unknown'});
      await t.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
    },
  );

  testWidgets(
    'thermostat and humidifier cards adapt to narrow grids and filter modes',
    (t) async {
      final client = _Client();
      await mount(
        t,
        client,
        dashboard({
          'type': 'grid',
          'columns': 3,
          'cards': [
            {
              'type': 'thermostat',
              'entity': ac,
              'features': [
                {
                  'type': 'climate-hvac-modes',
                  'hvac_modes': ['heat', 'heat_cool', 'off'],
                },
              ],
            },
            {
              'type': 'humidifier',
              'entity': dryer,
              'features': [
                {'type': 'humidifier-toggle'},
              ],
            },
          ],
        }),
        size: const Size(360, 800),
      );
      expect(find.byTooltip('Cool'), findsNothing);
      expect(find.byTooltip('Heat cool'), findsNothing);
      expect(find.byTooltip('Increase target temperature'), findsOneWidget);
      expect(find.byTooltip('Increase target humidity'), findsOneWidget);
      await t.tap(find.byTooltip('Heat'));
      await t.pumpAndSettle();
      expect(client.sent.single.$3, {'hvac_mode': 'heat'});
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(client.sent.last.$1, dryer);
      expect(client.sent.last.$2, 'toggle');
    },
  );

  testWidgets('plain tile opens climate controls in details', (t) async {
    final client = _Client();
    client.update(ac, 'dry', {});
    await mount(t, client, dashboard({'type': 'tile', 'entity': ac}));
    await t.tap(find.text('Workshop'));
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await t.tap(find.byTooltip('Decrease target temperature'));
    await t.pumpAndSettle();
    expect(client.sent.single.$3, {'temperature': 19.5});
    expect(find.byType(DropdownButton<String>), findsOneWidget);
  });

  testWidgets('read-only parent locks both cards and details', (t) async {
    final client = _Client();
    await mount(
      t,
      client,
      dashboard({
        'type': 'vertical-stack',
        'read_only': true,
        'cards': [acTile, dryerTile],
      }),
    );
    await t.tap(find.text('Workshop'));
    await t.pumpAndSettle();
    expect(find.text('Read-only'), findsOneWidget);
    expect(find.byTooltip('Increase target temperature'), findsNothing);
    expect(find.byTooltip('Increase target humidity'), findsNothing);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(client.sent, isEmpty);
  });
}
