import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/lovelace/inventory.dart';
import 'package:dashboard_companion/state/layout_cache.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:dashboard_companion/ui/more_info.dart';
import 'package:dashboard_companion/ui/tile_features.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_test.dart' show TestClient;

class _LightClient extends TestClient {
  final levels = <int>[];

  @override
  Future<void> call(String id, String service, Json data) async {
    expect(id, 'light.ceiling');
    expect(service, 'turn_on');
    levels.add(data['brightness'] as int);
  }
}

Json fixture() =>
    jsonDecode(File('test/fixtures/lounge.json').readAsStringSync()) as Json;

Json state(String value, String name, [Json attrs = const {}]) => {
  's': value,
  'lc': 1,
  'c': 'x',
  'a': {'friendly_name': name, ...attrs},
};

TestClient panel() {
  final client = TestClient();
  client.metadata['auth/current_user'] = {'id': 'panel'};
  client.panels.addAll({
    for (final path in ['lovelace', 'dashboard-kitchen', 'admin'])
      path: {
        'url_path': path,
        'component_name': 'lovelace',
        'require_admin': path == 'admin',
      },
  });
  client.store.apply({
    'a': {
      'light.wall': state('on', 'Wall'),
      'light.ceiling': state('on', 'Ceiling', {
        'brightness': 170,
        'supported_color_modes': ['brightness'],
      }),
      'sensor.temp': state('21.5', 'Temperature', {
        'device_class': 'temperature',
        'unit_of_measurement': '°C',
      }),
      'sensor.power': state('140', 'Power', {
        'device_class': 'power',
        'unit_of_measurement': 'W',
      }),
      'cover.garden': state('open', 'Garden blinds', {
        'current_position': 40,
        'supported_features': 15,
      }),
    },
  });
  return client;
}

Future<void> mount(
  WidgetTester t,
  TestClient client,
  Json config, {
  Size size = const Size(480, 960),
  Brightness mode = Brightness.light,
  bool cached = false,
  void Function(String)? reload,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Roboto',
        visualDensity: VisualDensity.compact,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff007c74),
          brightness: mode,
        ),
      ),
      home: HomePage(
        client: client,
        dashboard: Dashboard(
          'lovelace',
          cached ? 'cached' : 'lovelace',
          config,
        ),
        readOnly: false,
        logout: () {},
        reload: (path) async => reload?.call(path),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Linux and macOS rasterize the same bundled fonts differently.
  final goldenDir = 'goldens/${Platform.operatingSystem}';
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT']!;
    final fonts = '$root/bin/cache/artifacts/material_fonts';
    Future<void> font(String family, String path) async {
      final loader = FontLoader(family)
        ..addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      await loader.load();
    }

    await font('Roboto', '$fonts/Roboto-Regular.ttf');
    await font('MaterialIcons', '$fonts/MaterialIcons-Regular.otf');
    await font('MDI', 'assets/fonts/materialdesignicons-webfont.ttf');
  });

  for (final size in [
    const Size(480, 480),
    const Size(393, 817),
    const Size(480, 960),
    const Size(360, 800),
  ]) {
    for (final mode in Brightness.values) {
      testWidgets('dashboard $size $mode', (t) async {
        final client = panel();
        await mount(t, client, fixture(), size: size, mode: mode);
        expect(find.text('Personal'), findsNothing);
        expect(find.text('Lamp details'), findsNothing);
        expect(find.text('21.5 °C'), findsOneWidget);
        expect(find.text('140 W'), findsOneWidget);
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile(
            '$goldenDir/${size.width.toInt()}x${size.height.toInt()}-${mode.name}.png',
          ),
        );
      });
    }
  }

  for (final size in [const Size(360, 800), const Size(480, 960)]) {
    testWidgets(
      'icon feedback fits the disc but taps reach the corners at $size',
      (t) async {
        await mount(t, panel(), fixture(), size: size);
        final icon = find.byTooltip('Toggle Reading lamp');
        final ink = t.widget<InkWell>(
          find.descendant(of: icon, matching: find.byType(InkWell)),
        );
        final disc = find.descendant(
          of: icon,
          matching: find.byType(DecoratedBox),
        );
        final path = ink.customBorder!.getOuterPath(t.getRect(icon));
        expect(path.getBounds(), t.getRect(disc));
        expect(path.contains(t.getTopLeft(disc) + const Offset(2, 2)), isFalse);

        await t.tapAt(t.getTopLeft(icon) + const Offset(4, 4));
        await t.pumpAndSettle();
        expect(find.text('Change the lamp?'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'separate gestures, confirmations, subview back and cross-dashboard navigation',
    (t) async {
      final client = panel();
      String? requested;
      await mount(t, client, fixture(), reload: (path) => requested = path);
      final icon = find.byTooltip('Toggle Reading lamp');
      await t.tap(icon);
      await t.pumpAndSettle();
      expect(find.text('Change the lamp?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(client.calls, 0);
      await t.tap(icon);
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(client.calls, 1);
      expect(find.text('Power'), findsNothing);
      await t.longPress(find.text('Reading lamp'));
      await t.pumpAndSettle();
      expect(find.text('Lamp details'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Overview'), findsOneWidget);
      await t.tap(find.text('Sensors'));
      await t.pumpAndSettle();
      expect(find.text('Room sensors'), findsOneWidget);
      await t.tap(find.text('Overview'));
      await t.pumpAndSettle();
      await t.tap(find.text('Kitchen'));
      await t.pumpAndSettle();
      expect(requested, 'dashboard-kitchen');
      await t.pumpWidget(
        MaterialApp(
          home: HomePage(
            client: client,
            dashboard: Dashboard(requested!, 'lovelace', {
              'views': [
                {'title': 'First view'},
                {
                  'cards': [
                    {'type': 'heading', 'heading': 'Kitchen view'},
                  ],
                },
              ],
            }),
            readOnly: false,
            logout: () {},
            reload: (path) async => requested = path,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Kitchen view'), findsOneWidget);
    },
  );

  testWidgets(
    'nested unknown controls stay read-only and ancestor visibility follows live changes',
    (t) async {
      final client = panel();
      await mount(t, client, {
        'views': [
          {
            'type': 'sections',
            'sections': [
              {
                'visibility': [
                  {
                    'condition': 'state',
                    'entity': 'sensor.other',
                    'state': 'on',
                  },
                ],
                'cards': [
                  {
                    'type': 'custom:group',
                    'cards': [
                      {
                        'type': 'vertical-stack',
                        'cards': [
                          {
                            'type': 'tile',
                            'entity': 'light.desk',
                            'features': [
                              {'type': 'toggle'},
                            ],
                          },
                          {
                            'type': 'entities',
                            'entities': ['light.wall'],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(find.byType(Switch), findsNothing);
      await t.tap(find.text('Reading lamp'));
      await t.pumpAndSettle();
      expect(find.text('Read-only'), findsOneWidget);
      client.store.apply({
        'r': ['sensor.other'],
      });
      await t.pumpAndSettle();
      expect(find.text('Entity unavailable.'), findsOneWidget);
      expect(find.text('Wall'), findsNothing);
      expect(client.calls, 0);
    },
  );

  testWidgets(
    'slider coalesces updates, flushes release and cancels after disposal',
    (t) async {
      final sent = <double>[];
      final ack = Completer<void>();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiveSlider(
              min: 0,
              max: 100,
              current: 0,
              submit: (v) async {
                sent.add(v);
                await ack.future;
              },
            ),
          ),
        ),
      );
      final slider = t.widget<Slider>(find.byType(Slider));
      for (var i = 1; i < 20; i++) {
        slider.onChanged!(i.toDouble());
      }
      expect(sent, [1]);
      slider.onChangeEnd!(55);
      ack.complete();
      await t.pump();
      expect(sent, [1, 55]);
      slider.onChanged!(60);
      slider.onChanged!(70);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      expect(sent, [1, 55, 60]);
    },
  );

  testWidgets('crowded tabs need distinct icons before hiding labels', (
    t,
  ) async {
    final client = panel();
    addTearDown(client.close);
    Json config(String lastIcon) => {
      'views': [
        for (final icon in ['home', 'lamp', 'bed', lastIcon].indexed)
          {
            'title': 'Tab ${icon.$1}',
            'icon': 'mdi:${icon.$2}',
            'cards': [
              {'type': 'heading', 'heading': 'Page ${icon.$1}'},
            ],
          },
      ],
    };
    const phone = Size(393, 817);
    await mount(t, client, config('fan'), size: phone);
    expect(find.text('Tab 3'), findsNothing);
    await t.tap(find.byTooltip('Tab 3'));
    await t.pumpAndSettle();
    expect(find.text('Page 3'), findsOneWidget);
    await mount(t, client, config('home'), size: phone);
    expect(find.text('Tab 3'), findsOneWidget);
    await mount(t, client, config('unknown-icon'), size: phone);
    expect(find.text('Tab 3'), findsOneWidget);
  });

  testWidgets('light details keep power and control live brightness', (
    t,
  ) async {
    final client = _LightClient();
    addTearDown(client.close);
    client.store.apply({
      'a': {
        'light.ceiling': state('on', 'Ceiling', {
          'brightness': 170,
          'supported_color_modes': ['color_temp'],
        }),
      },
    });
    await mount(t, client, fixture(), size: const Size(480, 480));
    await t.tap(find.text('Ceiling'));
    await t.pumpAndSettle();

    final sheet = find.byType(MoreInfo);
    final slider = find.descendant(of: sheet, matching: find.byType(Slider));
    expect(find.widgetWithText(SwitchListTile, 'Power'), findsOneWidget);
    expect(t.widget<Slider>(slider).value, 170);
    expect(find.widgetWithText(MoreInfo, '67%'), findsOneWidget);
    await t.drag(slider, const Offset(250, 0));
    await t.pumpAndSettle();
    expect(client.levels.last, 255);

    client.store.apply({
      'c': {
        'light.ceiling': {
          '+': {
            'a': {'brightness': 51},
          },
        },
      },
    });
    await t.pump();
    expect(t.widget<Slider>(slider).value, 51);
    expect(find.widgetWithText(MoreInfo, '20%'), findsOneWidget);
  });

  testWidgets('on/off lights only show power in details', (t) async {
    final client = panel();
    addTearDown(client.close);
    await mount(t, client, fixture());
    await t.tap(find.text('Wall'));
    await t.pumpAndSettle();
    expect(find.widgetWithText(SwitchListTile, 'Power'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(MoreInfo), matching: find.byType(Slider)),
      findsNothing,
    );
  });

  testWidgets('light tiles use live brightness only when on', (t) async {
    final client = panel();
    addTearDown(client.close);
    await mount(t, client, fixture());
    final tile = find.widgetWithText(EntityCard, 'Ceiling');
    Finder level(String text) =>
        find.descendant(of: tile, matching: find.text(text));
    expect(level('67%'), findsOneWidget);
    for (final (state, brightness, expected) in [
      ('on', 255, '100%'),
      ('on', 1, '1%'),
      ('off', 140, 'Off'),
      ('on', 300, 'On'),
      ('unavailable', 125, 'Unavailable'),
    ]) {
      client.store.apply({
        'c': {
          'light.ceiling': {
            '+': {
              's': state,
              'a': {'brightness': brightness},
            },
          },
        },
      });
      await t.pump();
      expect(level(expected), findsOneWidget);
    }
  });

  testWidgets('a single switch follows the tile width in a horizontal stack', (
    t,
  ) async {
    final client = panel();
    final config = fixture();
    config['views'][0]['sections'] = [
      {
        'cards': [
          {
            'type': 'horizontal-stack',
            'cards': [
              {
                'type': 'tile',
                'entity': 'light.desk',
                'name': 'Tuin',
                'features': [
                  {'type': 'toggle'},
                ],
              },
              {'type': 'tile', 'entity': 'light.wall'},
            ],
          },
        ],
      },
    ];
    await mount(t, client, config, size: const Size(668, 800));
    final toggle = find.byType(Switch);
    final tile = find.widgetWithText(EntityCard, 'Tuin');
    expect(t.getCenter(toggle).dy, t.getCenter(tile).dy);
    expect(t.getTopLeft(toggle).dx, greaterThan(t.getCenter(tile).dx));
    expect(
      t.getSize(tile).height,
      t.getSize(find.widgetWithText(EntityCard, 'Wall')).height,
    );
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(client.calls, 1);

    t.view.physicalSize = const Size(393, 817);
    await t.pumpAndSettle();
    expect(t.getSize(tile).height, 64);
    expect(t.getCenter(toggle).dy, t.getCenter(tile).dy);
    t.view.physicalSize = const Size(480, 480);
    await t.pumpAndSettle();
    expect(t.getSize(tile).height, 52);

    t.view.physicalSize = const Size(320, 800);
    await t.pumpAndSettle();
    expect(t.getCenter(toggle).dx, t.getCenter(tile).dx);
    expect(
      t.getTopLeft(toggle).dy,
      greaterThan(t.getBottomLeft(find.text('Tuin')).dy),
    );
  });

  testWidgets(
    'brightness fits beside the label like a switch and stays draggable',
    (t) async {
      final client = _LightClient();
      addTearDown(client.close);
      client.store.apply({
        'a': {
          'light.wall': state('on', 'Tuin'),
          'light.ceiling': state('on', 'Slaapkamer', {
            'brightness': 140,
            'supported_color_modes': ['brightness'],
          }),
        },
      });
      final config = fixture();
      config['views'][0]['sections'] = [
        {
          'cards': [
            {
              'type': 'horizontal-stack',
              'cards': [
                {
                  'type': 'tile',
                  'entity': 'light.wall',
                  'color': 'orange',
                  'icon': 'mdi:string-lights',
                  'features': [
                    {'type': 'toggle'},
                  ],
                },
                {
                  'type': 'tile',
                  'entity': 'light.ceiling',
                  'color': 'deep-purple',
                  'icon': 'mdi:bed',
                  'features': [
                    {'type': 'light-brightness'},
                  ],
                },
              ],
            },
          ],
        },
      ];
      await mount(
        t,
        client,
        config,
        size: const Size(516, 480),
        mode: Brightness.dark,
      );
      final tile = find.widgetWithText(EntityCard, 'Slaapkamer');
      final slider = find.byType(Slider);
      expect(
        t.getSize(tile).height,
        t.getSize(find.widgetWithText(EntityCard, 'Tuin')).height,
      );
      expect(t.getCenter(slider).dy, t.getCenter(find.byType(Switch)).dy);
      expect(t.getSize(slider).height, 48);
      expect(
        t.getTopLeft(slider).dx,
        greaterThan(t.getTopRight(find.text('Slaapkamer')).dx),
      );
      await t.drag(slider, const Offset(60, 0));
      await t.pumpAndSettle();
      expect(client.levels.last, 255);

      for (final width in [360.0, 393.0, 430.0]) {
        t.view.physicalSize = Size(width, 852);
        await t.pumpAndSettle();
        expect(t.getSize(tile).height, 64);
        expect(t.getCenter(slider).dy, t.getCenter(find.byType(Switch)).dy);
        expect(t.getSize(slider).height, 48);
        expect(t.getSize(slider).width, greaterThanOrEqualTo(64));
      }
      t.view.physicalSize = const Size(393, 852);
      await t.pumpAndSettle();
      await t.drag(slider, const Offset(-45, 0));
      await t.pumpAndSettle();
      expect(client.levels.last, 1);

      t.view.physicalSize = const Size(320, 480);
      await t.pumpAndSettle();
      expect(t.getCenter(slider).dx, t.getCenter(tile).dx);
      expect(
        t.getTopLeft(slider).dy,
        greaterThan(t.getBottomLeft(find.text('Slaapkamer')).dy),
      );
    },
  );

  Json columnDashboard(String type, {int? limit, int count = 5}) {
    final cards = [
      for (var i = 0; i < count; i++)
        {
          'type': 'tile',
          'entity': 'light.wall',
          'name': 'Lamp $i',
          'grid_options': {'columns': 12},
        },
    ];
    return {
      'views': [
        {
          'type': type,
          'max_columns': ?limit,
          if (type == 'sections')
            'sections': [
              for (final card in cards)
                {
                  'cards': [card],
                },
            ]
          else
            'cards': cards,
        },
      ],
    };
  }

  Future<void> checkColumns(WidgetTester t, double width, int expected) async {
    t.view.physicalSize = Size(width, 800);
    await t.pumpAndSettle();
    final cards = find.byType(EntityCard);
    expect(cards, findsNWidgets(5));
    final positions = {
      for (var i = 0; i < 5; i++) t.getTopLeft(cards.at(i)).dx,
    };
    expect(positions, hasLength(expected), reason: 'At width $width');
  }

  testWidgets('sections resize at HA breakpoints and centre a narrow view', (
    t,
  ) async {
    await mount(t, panel(), columnDashboard('sections'));
    await checkColumns(t, 320, 1);
    await checkColumns(t, 668, 1);
    final first = find.byType(EntityCard).first;
    expect(t.getSize(first).width, 652);
    expect(t.getCenter(first).dx, 334);
    await checkColumns(t, 735, 1);
    await checkColumns(t, 736, 2);
    await checkColumns(t, 1087, 2);
    await checkColumns(t, 1088, 3);
    await checkColumns(t, 1439, 3);
    await checkColumns(t, 1440, 4);
    await checkColumns(t, 1800, 4);
    await checkColumns(t, 668, 1);
  });

  testWidgets('sections respect max_columns and avoid empty columns', (
    t,
  ) async {
    await mount(t, panel(), columnDashboard('sections', limit: 2));
    await checkColumns(t, 1440, 2);
    await mount(
      t,
      panel(),
      columnDashboard('sections', count: 1),
      size: const Size(1000, 800),
    );
    expect(t.getSize(find.byType(EntityCard)).width, 700);
    expect(t.getCenter(find.byType(EntityCard)).dx, 500);
  });

  testWidgets('masonry uses its own breakpoints up to four columns', (t) async {
    await mount(t, panel(), columnDashboard('masonry'));
    await checkColumns(t, 599, 1);
    await checkColumns(t, 600, 2);
    await checkColumns(t, 899, 2);
    await checkColumns(t, 900, 3);
    await checkColumns(t, 1199, 3);
    await checkColumns(t, 1200, 4);
    await checkColumns(t, 1500, 4);
    await checkColumns(t, 393, 1);
  });

  for (final type in ['masonry', 'sidebar', 'sections', 'panel']) {
    testWidgets('$type builds long nested stacks lazily and scrolls', (
      t,
    ) async {
      final cards = [
        {
          'type': 'vertical-stack',
          'cards': [
            for (var i = 0; i < 200; i++)
              {'type': 'tile', 'entity': 'light.desk', 'name': 'Lamp $i'},
          ],
        },
      ];
      await mount(t, panel(), {
        'views': [
          {
            'type': type,
            if (type == 'sections')
              'sections': [
                {'cards': cards},
              ]
            else
              'cards': cards,
          },
        ],
      }, size: const Size(1000, 600));
      expect(find.byType(EntityCard).evaluate().length, lessThan(60));
      expect(find.text('Lamp 199'), findsNothing);
      await t.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await t.pumpAndSettle();
      expect(find.text('Lamp 0'), findsNothing);
    });
  }

  testWidgets(
    'cached preview has geometry only, with no protected values or controls',
    (t) async {
      final config = fixture();
      final preview = layoutPreview(Dashboard('lovelace', 'lovelace', config))!;
      expect(
        jsonEncode(preview),
        isNot(
          matches(
            RegExp(
              'lamp|entity|sensor|garden|action|/lovelace',
              caseSensitive: false,
            ),
          ),
        ),
      );
      await mount(t, panel()..close(), preview, cached: true);
      expect(find.textContaining('Cached layout'), findsOneWidget);
      expect(find.byType(EntityCard), findsNothing);
      expect(find.byType(Slider), findsNothing);
      config['views'][0]['visible'] = false;
      expect(layoutPreview(Dashboard('lovelace', 'lovelace', config)), isNull);
    },
  );

  test(
    'shared report counts each configured card including conditional child',
    () {
      final config = fixture();
      final normalizer = CardNormalizer()..dashboard(config);
      final inventory = Inventory()..add(config);
      expect(normalizer.entries.map((c) => c.path).toSet(), hasLength(13));
      expect(inventory.cards, 13);
      expect(inventory.report()['support'], {
        'supported': 11,
        'simplified': 1,
        'adapted': 1,
      });
    },
  );
  testWidgets(
    'dashboard picker filters admin routes and offers sign-out when offline',
    (t) async {
      final client = panel();
      String? selection;
      await mount(t, client, fixture(), reload: (path) => selection = path);
      await t.tap(find.byTooltip('Dashboards'));
      await t.pumpAndSettle();
      expect(find.text('admin'), findsNothing);
      await t.tap(find.text('dashboard-kitchen'));
      await t.pumpAndSettle();
      expect(selection, 'dashboard-kitchen');
      client.close();
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Dashboards'));
      await t.pumpAndSettle();
      expect(find.text('Sign out'), findsOneWidget);
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, 'Home')).enabled,
        isFalse,
      );
    },
  );

  testWidgets(
    'disabled icon consumes no body action, independent double tap and hold',
    (t) async {
      final client = panel();
      final config = fixture();
      final tile = config['views'][0]['sections'][0]['cards'][1];
      tile['icon_tap_action'] = {'action': 'none'};
      tile['icon_double_tap_action'] = {'action': 'toggle'};
      tile['icon_hold_action'] = {'action': 'more-info'};
      await mount(t, client, config);
      final icon = find.byTooltip('Reading lamp');
      await t.tap(icon);
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Power'), findsNothing);
      expect(client.calls, 0);
      await t.tap(icon);
      await t.pump(const Duration(milliseconds: 80));
      await t.tap(icon);
      await t.pumpAndSettle();
      expect(client.calls, 1);
      await t.longPress(icon);
      await t.pumpAndSettle();
      expect(find.text('Power'), findsOneWidget);
      expect(find.text('Lamp details'), findsNothing);
    },
  );

  testWidgets('returning from a tab preserves the scrolled view', (t) async {
    final client = panel();
    final config = fixture();
    config['views'][0] = {
      'title': 'List',
      'cards': [
        for (var i = 0; i < 60; i++)
          {'type': 'tile', 'entity': 'light.desk', 'name': 'Lamp $i'},
      ],
    };
    await mount(t, client, config);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -920));
    await t.pumpAndSettle();
    double offset() => t
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    final position = offset();
    expect(position, greaterThan(0));
    await t.tap(find.text('Sensors'));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(offset(), position);
  });
  testWidgets('sections pair default tiles and respect explicit full width', (
    t,
  ) async {
    final config = fixture();
    final cards = config['views'][0]['sections'][0]['cards'] as List;
    cards[1].remove('grid_options');
    cards[2].remove('grid_options');
    cards.add({
      'type': 'tile',
      'entity': 'sensor.temp',
      'name': 'Full',
      'grid_options': {'columns': 12},
    });
    await mount(t, panel(), config, size: const Size(393, 817));
    Rect tile(String name) => t.getRect(find.widgetWithText(EntityCard, name));
    expect(tile('Wall').top, tile('Reading lamp').top);
    expect(tile('Wall').height, 64);
    expect(tile('Full').width, greaterThan(2 * tile('Wall').width));
    expect(tile('Ceiling').width, tile('Full').width);
  });
}
