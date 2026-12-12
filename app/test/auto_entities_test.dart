import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/auto_entities.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/lovelace/inventory.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/dashboard_image.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lovelace_test.dart' show mount, panel, state;
import 'home_test.dart' show TestClient;

class _TemplateClient extends TestClient {
  void Function(Object?)? render;

  @override
  VoidCallback watchTemplateResult(
    String template,
    void Function(Object?) update, {
    Json? config,
  }) {
    expect(config?['filter']['template'], template);
    render = update;
    return () => render = null;
  }
}

Json dashboard(Json card) => {
  'views': [
    {
      'cards': [card],
    },
  ],
};

Json auto(List<Json> include, {List<Json> exclude = const []}) => {
  'type': 'custom:auto-entities',
  'card': {'type': 'entities', 'title': 'Matches'},
  'filter': <String, dynamic>{'include': include, 'exclude': exclude},
};

void main() {
  testWidgets('refresh keeps tabs, controls and template rows in place', (
    t,
  ) async {
    final client = _TemplateClient();
    addTearDown(client.close);
    Future<void> load() => mount(
      t,
      client,
      {
        'views': [
          {
            'title': 'Overview',
            'type': 'sections',
            'sections': [
              {
                'cards': [
                  {
                    'type': 'tile',
                    'entity': 'light.desk',
                    'features': [
                      {'type': 'toggle'},
                    ],
                  },
                  {
                    'type': 'custom:auto-entities',
                    'filter': {'template': '{{ matches }}'},
                    'else': {'type': 'markdown', 'content': 'All clear'},
                  },
                  {'type': 'heading', 'heading': 'Below'},
                ],
              },
            ],
          },
          {'title': 'Other', 'cards': []},
        ],
      },
      reload: (_) {
        client.switching = true;
        client.onInvalidated!();
      },
    );

    await load();
    expect(find.textContaining('Unavailable'), findsNothing);
    expect(find.textContaining('All clear'), findsNothing);
    final tab = t.getTopLeft(find.text('Overview'));
    final toggle = t.getTopLeft(find.byType(Switch));
    final initial = t.getTopLeft(find.text('Below'));
    client.render!([]);
    await t.pump();
    final below = t.getTopLeft(find.text('Below'));
    expect(below.dy, greaterThan(initial.dy));
    void checkPositions() {
      expect(t.getTopLeft(find.text('Overview')), tab);
      expect(t.getTopLeft(find.byType(Switch)), toggle);
      expect(t.getTopLeft(find.text('Below')), below);
      expect(find.textContaining('All clear'), findsOneWidget);
    }

    checkPositions();
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byTooltip('Refresh'));
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(client.canWrite, isFalse);
      checkPositions();
      await t.tapAt(t.getCenter(find.byType(Switch)));
      await t.pump(const Duration(milliseconds: 100));
      expect(client.calls, 0);
      client.switching = false;
      await load();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      checkPositions();
      client.render!([]);
      await t.pump();
      checkPositions();
    }
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(client.calls, 1);
    client.close();
    await t.pumpAndSettle();
    expect(find.text('Offline · Showing last known state'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('only identical templates on the same connection retain rows', (
    t,
  ) async {
    final client = _TemplateClient();
    final other = _TemplateClient();
    addTearDown(client.close);
    addTearDown(other.close);
    Future<void> load(_TemplateClient c, String title) => mount(
      t,
      c,
      dashboard({
        'type': 'custom:auto-entities',
        'card': {'type': 'entities', 'title': title},
        'filter': {'template': '{{ matches }}'},
      }),
    );
    await load(client, 'First');
    client.render!(['light.desk', 'sensor.other']);
    await t.pump();
    expect(find.byType(EntityCard), findsNWidgets(2));
    await load(client, 'First');
    expect(find.byType(EntityCard), findsNWidgets(2));
    client.render!(null);
    await t.pump();
    expect(find.textContaining('Unavailable'), findsOneWidget);
    expect(find.byType(EntityCard), findsNothing);
    client.render!(['light.desk']);
    await t.pump();
    await load(client, 'Changed');
    expect(find.byType(EntityCard), findsNothing);
    client.render!(['light.desk']);
    await t.pump();
    expect(find.byType(EntityCard), findsOneWidget);
    await load(other, 'Changed');
    expect(find.byType(EntityCard), findsNothing);
    expect(client.render, isNull);
  });

  testWidgets(
    'template grid distinguishes errors, empty and populated results',
    (t) async {
      final client = _TemplateClient();
      final config = <String, dynamic>{
        'type': 'custom:auto-entities',
        'card_param': 'cards',
        'card': {'type': 'grid', 'square': false, 'columns': 2},
        'filter': {'template': '{{ cards | to_json }}'},
        'else': {'type': 'markdown', 'content': 'All clear'},
      };
      await mount(t, client, dashboard(config));
      expect(find.text('All clear'), findsNothing);
      client.render!([]);
      await t.pumpAndSettle();
      expect(find.textContaining('All clear'), findsOneWidget);
      client.render!([
        {'type': 'picture-entity', 'entity': 'light.desk', 'name': 'Desk'},
      ]);
      await t.pumpAndSettle();
      expect(find.text('Desk'), findsOneWidget);
      expect(find.textContaining('All clear'), findsNothing);
      expect(
        t.widget<EntityCard>(find.byType(EntityCard)).spec.readOnly,
        isTrue,
      );
      client.render!([
        {
          'type': 'picture',
          'image': '/local/example.png',
          'tap_action': {'action': 'more-info', 'entity': 'light.desk'},
        },
      ]);
      await t.pumpAndSettle();
      expect(find.text('Reading lamp'), findsOneWidget);
      expect(
        t.widget<EntityCard>(find.byType(EntityCard)).spec.readOnly,
        isTrue,
      );
      expect(
        t.widget<DashboardImage>(find.byType(DashboardImage)).source,
        '/local/example.png',
      );
      client.render!('[{"type":"tile","entity":"light.desk"}]');
      await t.pumpAndSettle();
      expect(find.text('Reading lamp'), findsOneWidget);
      expect(
        t.widget<EntityCard>(find.byType(EntityCard)).spec.readOnly,
        isTrue,
      );
      for (final invalid in [
        null,
        'broken',
        '[',
        [
          {'type': 'tile', 'entity': 'light.desk'},
          {'type': 'unknown'},
        ],
      ]) {
        client.render!(invalid);
        await t.pumpAndSettle();
        expect(find.byType(EntityCard), findsNothing);
        expect(find.textContaining('All clear'), findsNothing);
        expect(find.textContaining('Unavailable'), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox());
      expect(client.render, isNull);
      expect(
        CardNormalizer().normalize(config, 'test', readOnly: true).kind,
        'placeholder',
      );
    },
  );

  test('template entities are included before exclusions and sorting', () {
    final client = panel();
    final config = auto(
      [
        {'entity_id': 'light.wall'},
      ],
      exclude: [
        {'state': 'off'},
      ],
    );
    config['filter']['template'] = '{{ lights }}';
    config['sort'] = {'method': 'name'};
    final card = AutoEntities.parse(config)!
      ..updateTemplate('light.desk, light.ceiling');
    final rows =
        card.resolve(client.store, client.registry)!['entities'] as List;
    expect(rows.map((row) => row['entity']), ['light.ceiling', 'light.wall']);
  });

  test('include groups, exclusions, options, unique and stable pagination', () {
    final client = panel();
    final config = auto(
      [
        {
          'domain': 'light',
          'options': {
            'name': 'Lamp this.entity_id',
            'tap_action': {'action': 'more-info', 'entity': 'this.entity_id'},
          },
          'sort': {'method': 'name', 'count': 2},
        },
        {'entity_id': 'light.*'},
      ],
      exclude: [
        {'name': 'W*'},
        {'domain': 'sensor'},
      ],
    )..['entities'] = ['sensor.temp', 'light.desk'];
    List<Json> rows() =>
        (AutoEntities.parse(config)!
                    .resolve(client.store, client.registry)!['entities']
                as List)
            .cast<Json>();
    expect(rows().map((row) => row['entity']), [
      'light.desk',
      'light.ceiling',
      'light.desk',
      'light.desk',
      'light.ceiling',
    ]);
    expect(rows()[1]['tap_action']['entity'], 'light.ceiling');
    expect(rows()[2]['name'], 'Lamp light.desk');
    config['unique'] = true;
    expect(rows(), hasLength(4));
    config['unique'] = 'entity';
    expect(rows(), hasLength(2));
    config['sort'] = {'method': 'state', 'first': 1, 'count': 1};
    expect(rows().single['name'], 'Lamp light.ceiling');
  });

  test('numeric comparisons, nested attributes, logic and reverse sort', () {
    final client = panel();
    client.store.apply({
      'a': {
        'sensor.low': state('9', 'Low', {
          'values': [2],
        }),
        'sensor.high': state('100', 'High', {
          'values': [3],
        }),
        'sensor.max': state('200', 'Max', {
          'values': [3],
        }),
      },
    });
    final config = auto([
      {
        'domain': 'sensor',
        'state 1': '>=9',
        'state 2': '< 200',
        'attributes': {'values:0': '> 1'},
        'not': {'state': 'unavailable'},
        'or': [
          {'name': 'High'},
          {'entity_id': 'sensor.*'},
        ],
      },
    ])..['sort'] = {'method': 'state', 'numeric': true, 'reverse': true};
    final result = AutoEntities.parse(config)!
        .resolve(client.store, client.registry);
    expect(result!['entities'], [
      {'entity': 'sensor.high'},
      {'entity': 'sensor.low'},
    ]);
  });

  test(
    'unsupported rules never produce a partial list or an empty fallback',
    () {
      final base = auto([
        {'domain': 'light'},
      ]);
      for (final config in [
        for (final rule in [
          {'integration': 'demo'},
          {
            'not': {'label': 'private'},
          },
          {'state': '/on|off/'},
          {'state': '> unknown'},
          {'attributes': []},
        ])
          auto(
            [
              {'domain': 'light'},
            ],
            exclude: [rule],
          ),
        {
          ...base,
          'filter': {'template': 'invalid template'},
        },
        {
          ...base,
          'filter': {
            'include': [
              {'domain': 'light'},
            ],
            'exclude': null,
          },
        },
        {
          ...base,
          'sort': {'method': 'area'},
        },
        {...base, 'card_param': 'badges'},
        {...base, 'else': {}},
        auto([
          {
            'domain': 'light',
            'options': {'eval_js': true},
          },
        ]),
      ]) {
        expect(
          CardNormalizer().normalize(config, 'test').kind,
          'placeholder',
          reason: '$config',
        );
      }
      final report = Inventory()..add(dashboard(base));
      expect(report.cards, 2);
      expect(report.report()['support'], {'adapted': 1, 'supported': 1});
    },
  );

  testWidgets('a grid switches between live tiles and its Markdown fallback', (
    t,
  ) async {
    final client = panel();
    final config =
        auto([
          {
            'domain': 'light',
            'state': 'off',
            'options': {
              'type': 'tile',
              'features': [
                {'type': 'toggle'},
              ],
            },
          },
        ])..addAll({
          'card': {'type': 'grid', 'columns': 2, 'square': false},
          'card_param': 'cards',
          'else': {'type': 'markdown', 'content': 'All lights on'},
        });
    await mount(t, client, dashboard(config));
    expect(find.text('Reading lamp'), findsOneWidget);
    expect(find.text('Ceiling'), findsNothing);
    expect(find.byType(Switch), findsOneWidget);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(client.calls, 1);
    await t.tap(find.text('Reading lamp'));
    await t.pumpAndSettle();
    client.store.apply({
      'c': {
        'light.desk': {
          '+': {'s': 'on'},
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.text('Entity unavailable.'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.textContaining('All lights on'), findsOneWidget);
    client.store.apply({
      'a': {'light.new': state('off', 'New light')},
    });
    await t.pumpAndSettle();
    expect(find.text('New light'), findsOneWidget);
    expect(find.textContaining('All lights on'), findsNothing);
    client.store.apply({
      'r': ['light.new'],
    });
    await t.pumpAndSettle();
    expect(find.textContaining('All lights on'), findsOneWidget);
  });

  testWidgets(
    'list follows sort and exclusion changes without rebuilding for unrelated updates',
    (t) async {
      final client = panel();
      final config =
          auto(
            [
              {'entity_id': 'sensor.*'},
            ],
            exclude: [
              {'state': 'on'},
              {'state': 'unavailable'},
            ],
          )..addAll({
            'show_empty': false,
            'sort': {'method': 'state', 'numeric': true, 'count': 1},
          });
      await mount(t, client, dashboard(config));
      expect(find.text('Temperature'), findsOneWidget);
      final spec = t.widget<EntityCard>(find.byType(EntityCard)).spec;
      Future<void> change(String id, String value) async {
        client.store.apply({
          'c': {
            id: {
              '+': {'s': value},
            },
          },
        });
        await t.pumpAndSettle();
      }

      await change('light.desk', 'on');
      expect(t.widget<EntityCard>(find.byType(EntityCard)).spec, same(spec));
      await change('sensor.power', '9');
      expect(find.text('Power'), findsOneWidget);
      await change('sensor.power', 'unavailable');
      expect(find.text('Temperature'), findsOneWidget);
      await change('sensor.temp', 'unavailable');
      expect(find.text('Matches'), findsNothing);
      await change('sensor.temp', '22');
      expect(find.text('Matches'), findsOneWidget);
    },
  );

  testWidgets('hidden empty lists release their space in a stack', (t) async {
    final client = panel();
    final config = auto([
      {'domain': 'fan'},
    ])..['show_empty'] = false;
    await mount(
      t,
      client,
      dashboard({
        'type': 'horizontal-stack',
        'cards': [
          config,
          {'type': 'tile', 'entity': 'light.desk'},
        ],
      }),
    );
    final lamp = find.byType(EntityCard);
    final fullWidth = t.getSize(lamp).width;
    expect(fullWidth, greaterThan(400));
    client.store.apply({
      'a': {'fan.new': state('on', 'New fan')},
    });
    await t.pumpAndSettle();
    expect(find.text('New fan'), findsOneWidget);
    expect(t.getSize(lamp.last).width, lessThan(fullWidth * .6));
  });

  testWidgets('registry area fallback, inherited read-only and visibility', (
    t,
  ) async {
    final client = panel();
    final config = auto([
      {'domain': 'light', 'area': 'Study'},
    ]);
    await mount(
      t,
      client,
      dashboard({
        'type': 'custom:unknown',
        'visibility': [
          {'condition': 'state', 'entity': 'sensor.other', 'state': 'on'},
        ],
        'cards': [config],
      }),
    );
    expect(find.text('Unavailable · custom:auto-entities'), findsOneWidget);
    client.registry = RegistryStore.from({
      'config/entity_registry/list_for_display': {
        'entities': [
          {'ei': 'light.desk', 'di': 'desk'},
          {'ei': 'light.wall', 'ai': 'office', 'hb': true},
        ],
      },
      'config/area_registry/list': [
        {'area_id': 'office', 'name': 'Study'},
      ],
      'config/device_registry/list': [
        {'id': 'desk', 'area_id': 'office'},
      ],
    });
    client.onRegistry!();
    await t.pumpAndSettle();
    expect(find.text('Wall'), findsNothing);
    expect(find.text('Reading lamp'), findsOneWidget);
    expect(t.widget<EntityCard>(find.byType(EntityCard)).spec.readOnly, isTrue);
    client.store.apply({
      'c': {
        'sensor.other': {
          '+': {'s': 'off'},
        },
      },
    });
    await t.pumpAndSettle();
    expect(find.text('Matches'), findsNothing);
  });
}
