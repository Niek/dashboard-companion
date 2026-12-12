import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/lovelace/auto_dashboard.dart';
import 'package:dashboard_companion/lovelace/entity_presenter.dart';
import 'package:dashboard_companion/lovelace/visibility.dart';
import 'package:dashboard_companion/state/entity_store.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/icons/mdi.dart';
import 'package:flutter_test/flutter_test.dart';

Json state(String value, [Json attrs = const {}]) => {
  's': value,
  'a': attrs,
  'c': 'id',
  'lc': 1,
};
void main() {
  final store = EntityStore()
    ..apply({
      'a': {
        'light.a': state('on'),
        'light.b': state('off'),
        'switch.c': state('on'),
        'sensor.temp': state('22.371', {'unit_of_measurement': '°C'}),
        'sensor.other': state('1'),
        'sensor.hidden': state('1'),
        'sensor.diag': state('1'),
        'sensor.config': state('1'),
      },
    }, snapshot: true);
  final registry = RegistryStore.from({
    'config/area_registry/list': [
      {'area_id': 'a', 'name': 'Office', 'floor_id': 'upper'},
      {'area_id': 'b', 'name': 'Den', 'floor_id': 'lower'},
    ],
    'config/floor_registry/list': [
      {'floor_id': 'upper', 'level': 1, 'name': 'Upstairs'},
      {'floor_id': 'lower', 'level': -1, 'name': 'Basement'},
    ],
    'config/device_registry/list': [
      {'id': 'dev', 'name': 'Device', 'name_by_user': 'Desk', 'area_id': 'a'},
    ],
    'config/entity_registry/list_for_display': {
      'entity_categories': {'0': 'config', '1': 'diagnostic'},
      'entities': [
        {'ei': 'sensor.hidden', 'hb': true},
        {'ei': 'sensor.diag', 'ec': 1},
        {'ei': 'sensor.config', 'ec': 0},
        {
          'ei': 'sensor.temp',
          'di': 'dev',
          'en': 'Temperature',
          'ic': 'mdi:thermometer',
          'dp': 1,
        },
        {'ei': 'light.a', 'di': 'dev', 'ai': 'b'},
        {'ei': 'light.b', 'ai': 'a'},
        {'ei': 'switch.c', 'ai': 'a'},
        {'ei': 'switch.forbidden', 'ai': 'a'},
      ],
    },
  });
  test('areas inherit devices, sort by floor, omit hidden and never expand permissions', () {
    final groups = sections(store, registry);
    expect(groups.map((s) => s.name), ['Den', 'Office', 'Sensor']);
    expect(groups.first.ids, ['light.a']);
    expect(groups[1].ids, ['light.b', 'switch.c', 'sensor.temp']);
    expect(groups.last.ids, ['sensor.other']);
    expect(sections(store, RegistryStore.from({})), isEmpty);
  });
  test('display precision, override order and dynamic icon names', () {
    final temp = EntityPresenter(
      'sensor.temp',
      store['sensor.temp']!,
      registry,
    );
    expect(temp.name, 'Desk Temperature');
    expect(temp.value, '22.4 °C');
    expect(temp.icon, mdi['thermometer']);
    final light = EntityPresenter(
      'light.a',
      store['light.a']!,
      registry,
      options: {'name': 'Lamp', 'icon': 'mdi:unknown-name'},
    );
    expect(light.name, 'Lamp');
    expect(light.icon, mdi['help-circle-outline']);
  });
  test(
    'only explicit Home or exact supported strategies generate controls',
    () {
      expect(Dashboard('home', 'home', null).nativeHome, isTrue);
      for (final config in <Json?>[
        null,
        {'views': []},
        {
          'strategy': {'type': 'map'},
        },
        {
          'strategy': {'type': 'areas', 'areas': []},
        },
        {
          'strategy': {
            'type': 'areas',
            'areas_display': {'hidden': 'a'},
          },
        },
        {
          'strategy': {
            'type': 'areas',
            'areas_options': {
              'a': {
                'groups_options': {
                  'lights': {
                    'hidden': [null],
                  },
                },
              },
            },
          },
        },
        {
          'strategy': {
            'type': 'areas',
            'areas_options': {
              'a': {'exclude': true},
            },
          },
        },
      ]) {
        expect(Dashboard('lovelace', 'lovelace', config).supported, isFalse);
      }
      expect(
        Dashboard('lovelace', 'lovelace', {
          'strategy': {'type': 'areas'},
        }).areas,
        isNotNull,
      );
      expect(Dashboard('missing', 'unavailable', null).supported, isFalse);
    },
  );
  test('Areas orders floors and rooms and omits hidden rooms entirely', () {
    final metadata = RegistryStore.from({
      'config/entity_registry/list_for_display': {'entities': []},
      'config/floor_registry/list': [
        {'floor_id': 'low', 'name': 'Lower'},
        {'floor_id': 'high', 'name': 'Upper'},
      ],
      'config/area_registry/list': [
        {'area_id': 'a', 'name': 'Office', 'floor_id': 'low'},
        {'area_id': 'b', 'name': 'Den', 'floor_id': 'low'},
        {'area_id': 'c', 'name': 'Bedroom', 'floor_id': 'high'},
        {'area_id': 'd', 'name': 'Private'},
        {'area_id': 'e', 'name': 'Garden'},
      ],
    });
    final areas = Dashboard('rooms', 'lovelace', {
      'strategy': {
        'type': 'areas',
        'floors_display': {
          'order': ['high'],
        },
        'areas_display': {
          'hidden': ['d'],
          'order': ['d', 'b', 'b'],
        },
      },
    }).areas!;
    final views = areas.views('rooms', store, metadata);
    final sections = views.first['sections'] as List;
    expect(sections.map((s) => s['cards'][0]['heading']), [
      'Upper',
      'Lower',
      'Other areas',
    ]);
    expect(sections[1]['cards'][1]['name'], 'Den');
    expect(sections[1]['cards'][2]['name'], 'Office');
    expect(views.map((v) => v['path']), [
      'home',
      'areas-b',
      'areas-a',
      'areas-c',
      'areas-e',
    ]);
    expect(areas.views('rooms', store, RegistryStore.from({})), isEmpty);
  });
  test(
    'visibility fails closed for unresolved conditions including under not',
    () {
      final rules = VisibilityRules(store, 'test', 480);
      const conditions = [
        {
          'condition': 'user',
          'users': ['test'],
        },
        {
          'condition': 'screen',
          'media_query': '(min-width: 380px) and (max-width: 480px)',
        },
        {
          'condition': 'or',
          'conditions': [
            {'condition': 'state', 'entity': 'light.a', 'state': 'off'},
            {
              'condition': 'numeric_state',
              'entity': 'sensor.temp',
              'above': 20,
            },
          ],
        },
      ];
      expect(rules.allows(conditions), isTrue);
      expect(dependencies(conditions), {'light.a', 'sensor.temp'});
      expect(VisibilityRules(store, 'other', 480).allows(conditions), isFalse);
      expect(VisibilityRules(store, null, 480).allows(conditions), isFalse);
      for (final missing in [
        {'condition': 'bogus'},
        {'condition': 'state', 'entity': 'unknown', 'state_not': 'off'},
      ]) {
        expect(
          rules.allows([
            {
              'condition': 'not',
              'conditions': [missing],
            },
          ]),
          isFalse,
        );
      }
    },
  );
  test('body and icon defaults, unknown overrides, read-only inheritance and service limits', () {
    final tile = CardSpec('light.a');
    expect(tile.tap(icon: false), Tap.info);
    expect(tile.tap(icon: true), Tap.toggle);
    for (final card in [
      CardSpec('light.a', options: {'type': 'custom:test'}),
      CardSpec('light.a', inheritedReadOnly: true),
    ]) {
      expect(card.readOnly, isTrue);
      expect(card.tap(icon: true), Tap.info);
    }
    for (final action in ['none', 'unsupported']) {
      expect(
        CardSpec(
          'light.a',
          options: {
            'icon_tap_action': {'action': action},
          },
        ).tap(icon: true),
        Tap.none,
      );
    }
    expect(
      allowedService('light.a', store['light.a']!, 'toggle', {
        'entity_id': 'all',
      }),
      isFalse,
    );
    expect(
      allowedService('sensor.temp', store['sensor.temp']!, 'toggle', {}),
      isFalse,
    );
    final number = Entity.decode(state('5', {'min': 0, 'max': 10}));
    expect(
      allowedService('number.test', number, 'set_value', {'value': 11}),
      isFalse,
    );
    expect(
      allowedService('number.test', number, 'set_value', {'value': 8}),
      isTrue,
    );
  });
}
