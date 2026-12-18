// Run with flutter test tool/store_screens.dart on macOS. No live HA connection.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/home_test.dart' show TestClient;
import '../test/lovelace_test.dart' show state;

const rooms = {
  'Living room': [
    'light.pendant',
    'light.lamp',
    'cover.front',
    'climate.lounge',
    'media_player.lounge',
    'sensor.temp',
  ],
  'Kitchen': [
    'light.counter',
    'light.island',
    'sensor.power',
    'media_player.kitchen',
  ],
  'Entrance': [
    'light.hall',
    'light.porch',
    'binary_sensor.door',
    'binary_sensor.motion',
  ],
  'Bedroom': ['light.bed', 'cover.bed', 'climate.bed', 'media_player.bed'],
  'Bathroom': [
    'humidifier.bath',
    'sensor.humidity',
    'light.mirror',
    'sensor.bath',
  ],
};

Json lamp(String name, int level, String icon) =>
    state(level > 0 ? 'on' : 'off', name, {
      'icon': 'mdi:$icon',
      'brightness': level,
      'supported_color_modes': ['brightness'],
    });
Json blind(String name, int position) => state('open', name, {
  'current_position': position,
  'supported_features': 15,
  'device_class': 'blind',
});
Json climate(String name, num current, num target) => state('heat', name, {
  'supported_features': 937,
  'hvac_modes': ['off', 'auto', 'cool', 'heat'],
  'temperature_unit': '°C',
  'temperature': target,
  'current_temperature': current,
  'min_temp': 15,
  'max_temp': 30,
  'target_temp_step': .5,
});
Json player(String room, String title, String artist, int index) =>
    state(index == 0 ? 'playing' : 'paused', room, {
      'media_title': title,
      'media_artist': artist,
      'entity_picture': '/local/album$index.png',
      'volume_level': [.42, .28, .18][index],
      'supported_features': 16445,
    });

class SampleHome extends TestClient {
  SampleHome({required bool native}) {
    panels['lovelace'] = {
      'title': 'Wall panel',
      'url_path': 'lovelace',
      'component_name': 'lovelace',
    };
    registry = RegistryStore.from({
      'config/floor_registry/list': [
        for (final (i, name) in ['Ground floor', 'First floor'].indexed)
          {'floor_id': '$i', 'name': name, 'level': i},
      ],
      'config/area_registry/list': [
        for (final (i, name) in rooms.keys.indexed)
          {'area_id': name, 'name': name, 'floor_id': i < 3 ? '0' : '1'},
      ],
      'config/device_registry/list': [],
      'config/entity_registry/list_for_display': {
        'entities': [
          for (final r in rooms.entries)
            for (final id in r.value) {'ei': id, 'ai': r.key},
          {'ei': 'weather.home', 'ai': 'Kitchen', 'hb': native},
        ],
      },
    });
    store.apply({
      'a': {
        'light.pendant': lamp('Pendant', 174, 'ceiling-light'),
        'light.lamp': lamp('Floor lamp', 94, 'floor-lamp'),
        'light.counter': lamp('Worktop', 0, 'led-strip-variant'),
        'light.island': lamp('Island', 214, 'ceiling-light-multiple'),
        'light.porch': lamp('Porch light', 196, 'outdoor-lamp'),
        'light.bed': lamp('Bedside', 56, 'lamp'),
        'light.mirror': lamp('Mirror', 0, 'mirror'),
        'sensor.temp': state('20.5', 'Temperature', {
          'device_class': 'temperature',
          'unit_of_measurement': '°C',
        }),
        'sensor.bath': state('22', 'Temperature', {
          'device_class': 'temperature',
          'unit_of_measurement': '°C',
        }),
        'sensor.power': state('324', 'Power', {
          'device_class': 'power',
          'unit_of_measurement': 'W',
        }),
        'sensor.humidity': state('58', 'Humidity', {
          'device_class': 'humidity',
          'unit_of_measurement': '%',
        }),
        'cover.front': blind('Garden blinds', 65),
        'cover.bed': blind(native ? 'Blinds' : 'Bedroom blinds', 25),
        'climate.lounge': climate('Living room', 20.5, 21),
        'climate.bed': climate('Bedroom', 17.5, 18),
        'humidifier.bath': state('on', 'Dehumidifier', {
          'device_class': 'dehumidifier',
          'humidity': 50,
          'current_humidity': 58,
          'min_humidity': 30,
          'max_humidity': 80,
          'target_humidity_step': 5,
        }),
        'weather.home': state('partlycloudy', 'Garden', {
          'temperature': 18,
          'temperature_unit': '°C',
          'humidity': 64,
          'wind_speed': 12,
          'wind_speed_unit': 'km/h',
        }),
        'binary_sensor.door': state('off', 'Front door', {
          'device_class': 'door',
        }),
        'binary_sensor.motion': state('off', 'Motion', {
          'device_class': 'motion',
        }),
        'light.hall': lamp('Hallway', 224, 'wall-sconce'),
        'media_player.lounge': player(
          'Living room',
          'Last Light',
          'Juniper Bay',
          0,
        ),
        'media_player.kitchen': player(
          'Kitchen',
          'On the Coast',
          'The Silver Tides',
          1,
        ),
        'media_player.bed': player('Bedroom', 'Moonrise', 'Lyra North', 2),
      },
    }, snapshot: true);
  }

  @override
  Future<Uint8List> loadImage(String source) async =>
      File('build/store/${source.split('/').last}').readAsBytesSync();

  @override
  VoidCallback watchForecast(
    String id,
    String type,
    void Function(List<Json>) callback,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      callback([
        for (final (i, condition) in [
          'sunny',
          'partlycloudy',
          'rainy',
          'cloudy',
          'sunny',
        ].indexed)
          {
            'datetime': '2026-06-0${i + 1}T12:00:00',
            'temperature': [22, 21, 17, 19, 23][i],
            'templow': [12, 14, 11, 10, 13][i],
            'condition': condition,
          },
      ]);
    });
    return () {};
  }
}

Json heading(String title, String icon) => {
  'type': 'heading',
  'heading': title,
  'icon': 'mdi:$icon',
};
Json tile(
  String id, {
  String? color,
  bool half = false,
  List<String> features = const [],
}) => {
  'type': 'tile',
  'entity': id,
  'color': ?color,
  if (half) 'grid_options': {'columns': 6},
  if (id.startsWith('climate.'))
    'state_content': ['state', 'current_temperature'],
  if (id.startsWith('humidifier.'))
    'state_content': ['state', 'current_humidity'],
  'features': [
    for (final feature in features)
      {
        'type': feature,
        if (feature == 'climate-hvac-modes') 'style': 'dropdown',
      },
  ],
};
Json dim(String id, String color) =>
    tile('light.$id', color: color, features: ['light-brightness']);
Json heat(String room) => tile(
  'climate.$room',
  color: 'deep-orange',
  features: ['target-temperature', 'climate-hvac-modes'],
);
Json media(String id) => {
  'type': 'media-control',
  'entity': 'media_player.$id',
};
final weather = [
  heading('Outside', 'weather-partly-cloudy'),
  {'type': 'weather-forecast', 'entity': 'weather.home'},
];

List<Json> viewsFor({required bool tablet, required bool apple}) {
  Json view(
    String title,
    String icon,
    List<List<Json>> sections, {
    bool badges = false,
  }) => {
    'title': title,
    'icon': 'mdi:$icon',
    'type': 'sections',
    'max_columns': 2,
    if (badges)
      'badges': title == 'Status'
          ? ['light.hall', 'light.porch', 'cover.front']
          : ['sensor.temp', 'sensor.humidity', 'sensor.power'],
    'sections': [
      for (final cards in sections) {'type': 'grid', 'cards': cards},
    ],
  };
  final lounge = [
    heading('Living room', 'sofa-outline'),
    dim('pendant', 'amber'),
    tile(
      'cover.front',
      color: 'teal',
      features: ['cover-position', 'cover-open-close'],
    ),
  ];
  final kitchen = [
    heading('Kitchen', 'silverware-fork-knife'),
    dim('island', 'amber'),
    tile('light.counter', half: true),
    tile('sensor.power', half: true),
  ];
  final bath = [
    heading('Bathroom', 'water-percent'),
    tile(
      'humidifier.bath',
      color: 'blue',
      features: ['target-humidity', 'humidifier-toggle'],
    ),
    if (tablet) ...[
      tile('sensor.bath', half: true),
      tile('sensor.humidity', half: true),
    ],
  ];
  return [
    view('Home', 'home-outline', [
      [...weather, ...lounge, if (!tablet) media('lounge')],
      if (tablet)
        [heading('Now playing', 'music'), media('lounge'), ...kitchen],
    ], badges: tablet),
    view('Lights', 'lightbulb-group-outline', [
      [
        heading('Downstairs', 'stairs-down'),
        for (final name in [
          'pendant',
          'lamp',
          'island',
          'counter',
          'hall',
          'porch',
        ])
          tile('light.$name', half: true, color: 'amber'),
        heading('Upstairs', 'stairs-up'),
        dim('bed', 'orange'),
        tile('light.mirror', half: true),
        tile('sensor.bath', half: true),
        if (!tablet)
          tile(
            'cover.bed',
            color: 'teal',
            features: ['cover-position', 'cover-open-close'],
          ),
      ],
      if (tablet)
        [
          heading('Brightness', 'brightness-6'),
          dim('hall', 'amber'),
          dim('lamp', 'orange'),
          dim('porch', 'amber'),
          dim('island', 'amber'),
        ],
    ], badges: !apple && !tablet),
    view('Status', 'chart-box-outline', [
      [
        ...weather,
        heading('Indoors', 'home-thermometer-outline'),
        tile('sensor.temp', half: true),
        tile('sensor.humidity', half: true),
        tile('sensor.power'),
        if (!tablet) ...[heading('Speakers', 'speaker'), media('lounge')],
      ],
      if (tablet)
        [
          heading('Speakers', 'speaker'),
          media('lounge'),
          media('kitchen'),
          media('bed'),
        ],
    ], badges: tablet),
    view('Climate', 'thermometer', [
      [heading('Heating', 'thermometer'), heat('lounge'), heat('bed')],
      [
        ...bath,
        if (tablet) ...[
          heading('Outside', 'weather-partly-cloudy'),
          {
            'type': 'weather-forecast',
            'entity': 'weather.home',
            'show_forecast': false,
          },
        ],
      ],
    ], badges: tablet || !apple),
    view('Music', 'music', [
      [
        heading('Now playing', 'music'),
        media('lounge'),
        heading('More speakers', 'speaker-multiple'),
        media('kitchen'),
        if (!tablet) media('bed'),
      ],
      if (tablet) [...lounge, ...kitchen],
    ], badges: !tablet && !apple),
  ];
}

Future<GlobalKey> mountScreen(
  WidgetTester t,
  TestClient client,
  Dashboard page, {
  required bool apple,
  required bool dark,
  required bool readOnly,
}) async {
  final key = GlobalKey();
  await t.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          platform: apple ? TargetPlatform.iOS : TargetPlatform.android,
          fontFamily: apple ? 'SF' : 'Roboto',
          visualDensity: VisualDensity.compact,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xff007c74),
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
        ),
        home: HomePage(
          client: client,
          dashboard: page,
          readOnly: readOnly,
          logout: () {},
          reload: (_) async {},
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return key;
}

Future<void> saveScreen(
  WidgetTester t,
  GlobalKey key,
  String name,
  double ratio,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/store/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
  await t.pumpWidget(const SizedBox());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts =
        "${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts";
    for (final entry in {
      'Roboto': [
        for (final weight in ['Regular', 'Medium', 'Bold'])
          '$fonts/Roboto-$weight.ttf',
      ],
      'SF': ['/System/Library/Fonts/SFNS.ttf'],
      'MaterialIcons': ['$fonts/MaterialIcons-Regular.otf'],
      'MDI': ['assets/fonts/materialdesignicons-webfont.ttf'],
    }.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      }
      await loader.load();
    }
  });
  // Recreate the two-tab layout in benchmark.md with fictional room names.
  // This is an illustration of the test, not a timing run.
  testWidgets('android-speed', (t) async {
    const names = [
      'Kitchen',
      'Bedroom',
      'Hallway',
      'Office',
      'Lounge',
      'Porch',
    ];
    const tabs = {'Lights': 'lightbulb', 'Fans': 'fan'};
    String id(String tab, int i) => 'input_boolean.${tab.toLowerCase()}_$i';
    final client = TestClient();
    addTearDown(client.close);
    client.store.apply({
      'a': {
        for (final tab in tabs.entries)
          for (final (i, room) in names.indexed)
            id(tab.key, i): state(i.isEven ? 'on' : 'off', room, {
              'icon': 'mdi:${tab.value}',
            }),
      },
    }, snapshot: true);
    final dashboard = Dashboard('lovelace', 'lovelace', {
      'title': 'Wall panel',
      'views': [
        for (final tab in tabs.entries)
          {
            'title': tab.key,
            'icon': 'mdi:${tab.value}',
            'type': 'sections',
            'max_columns': 1,
            'sections': [
              {
                'type': 'grid',
                'cards': [
                  for (var i = 0; i < names.length; i++)
                    tile(id(tab.key, i), half: true, color: 'amber'),
                ],
              },
            ],
          },
      ],
    });
    const ratio = 4.0;
    t.view.devicePixelRatio = ratio;
    t.view.physicalSize = const Size(306, 320) * ratio;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final key = await mountScreen(
      t,
      client,
      dashboard,
      apple: false,
      dark: true,
      readOnly: true,
    );
    expect(find.text('Read-only'), findsOneWidget);
    final viewport = t.getRect(find.byKey(key));
    for (final room in names) {
      expect(find.text(room), findsOneWidget);
    }
    for (final value in ['On', 'Off']) {
      final values = find.text(value);
      expect(values, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        final rect = t.getRect(values.at(i));
        expect(viewport.contains(rect.bottomRight), isTrue);
        expect(rect.center.dx < viewport.center.dx, value == 'On');
      }
    }
    await saveScreen(t, key, 'android-speed', ratio);
  });

  for (final apple in [false, true]) {
    for (final tablet in [false, true]) {
      final views = viewsFor(tablet: tablet, apple: apple);
      for (var i = 0; i <= views.length + (apple ? 0 : 1); i++) {
        final name =
            "${apple ? 'ios' : 'android'}-${tablet ? 'wide' : 'phone'}-${i + 1}";
        testWidgets(name, (t) async {
          final native = i == views.length;
          final startup = i > views.length;
          if (!apple) {
            const channel = MethodChannel('dashboard/startup');
            final messenger = t.binding.defaultBinaryMessenger;
            messenger.setMockMethodCallHandler(channel, (call) async {
              expect(call.method, 'getEnabled');
              return true;
            });
            addTearDown(
              () => messenger.setMockMethodCallHandler(channel, null),
            );
          }
          final client = SampleHome(native: native);
          addTearDown(client.close);
          final dark = [0, 2, 4, 6].contains(i);
          final page = native
              ? Dashboard('home', 'home', null)
              : Dashboard('lovelace', 'lovelace', {
                  'title': 'Wall panel',
                  'views': views,
                });
          final ratio = tablet ? 3.0 : 3.5;
          t.view.devicePixelRatio = ratio;
          t.view.physicalSize =
              (tablet
                  ? Size(native ? 784 : 900, 650)
                  : Size(
                      390,
                      [
                        768.0,
                        apple ? 680.0 : 736.0,
                        744.0,
                        apple ? 754.0 : 802.0,
                        804.0,
                        746.0,
                        712.0,
                      ][i],
                    )) *
              ratio;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final key = await mountScreen(
            t,
            client,
            page,
            apple: apple,
            dark: dark,
            readOnly: i == 2,
          );
          if (!native && !startup && i > 0) {
            await t.tap(
              tablet
                  ? find.text(views[i]['title'] as String).first
                  : find.byTooltip(views[i]['title'] as String),
            );
            await t.pumpAndSettle();
          }
          if (startup) {
            await t.tap(find.byTooltip('Dashboards'));
            await t.pumpAndSettle();
            expect(
              t
                  .widget<SwitchListTile>(
                    find.widgetWithText(SwitchListTile, 'Open after restart'),
                  )
                  .value,
              isTrue,
            );
          }
          if (native) expect(find.text('First floor'), findsWidgets);
          if (i == 2) expect(find.text('Read-only'), findsOneWidget);
          final images = [1, 0, tablet ? 3 : 1, 0, tablet ? 2 : 3, 0, 1];
          for (var j = 0; j < 80; j++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await t.pump();
            if (find.byType(RawImage).evaluate().length >= images[i] &&
                find.byType(CircularProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          await t.pumpAndSettle();
          expect(find.text('Unavailable'), findsNothing);
          expect(find.text('Forecast unavailable'), findsNothing);
          if (i == 0 || i == 2) expect(find.text('Mon'), findsOneWidget);
          expect(
            find.text(
              [
                'Outside',
                'Downstairs',
                'Indoors',
                'Heating',
                'Now playing',
                'Ground floor',
                'Open after restart',
              ][i],
            ),
            findsWidgets,
          );
          expect(find.byType(RawImage), findsAtLeastNWidgets(images[i]));
          await saveScreen(t, key, name, ratio);
        });
      }
    }
  }
}
