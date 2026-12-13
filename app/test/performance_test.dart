import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/ui/dashboard_image.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, panel, state;

class _Pictures extends TestClient {
  late Uint8List data;
  int requests = 0;
  Duration delay = Duration.zero;

  @override
  bool canReuseImage(String source) => !closed && !refreshing;

  @override
  Future<Uint8List> loadImage(String source) async {
    requests++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return data;
  }
}

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1600, 900);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

Future<void> _wait(WidgetTester t, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump();
  }
  expect(ready(), isTrue);
}

void main() {
  for (final layout in ['sections', 'masonry']) {
    testWidgets(
      '$layout restores a camera on the first frame of four scroll returns',
      (t) async {
        final client = _Pictures()
          ..data = (await t.runAsync(_png))!
          ..delay = const Duration(milliseconds: 500);
        addTearDown(client.close);
        client.store.apply({
          'a': {'camera.door': state('idle', 'Door')},
        });
        final cards = [
          {'type': 'picture-entity', 'entity': 'camera.door'},
          for (var i = 0; i < 70; i++)
            {
              'type': 'tile',
              'entity': 'light.desk',
              'name': 'Lamp $i',
              'grid_options': {'columns': 12},
            },
        ];
        await mount(t, client, {
          'views': [
            {
              'type': layout,
              if (layout == 'sections')
                'sections': [
                  {'cards': cards},
                ]
              else
                'cards': cards,
            },
          ],
        }, size: const Size(480, 800));
        final position = t
            .state<ScrollableState>(find.byType(Scrollable).last)
            .position;
        final raw = find.byType(RawImage);
        Future<ui.Image> receive({ui.Image? previous}) async {
          await t.pump(client.delay);
          await _wait(t, () {
            if (previous != null) expect(raw, findsOneWidget);
            return raw.evaluate().isNotEmpty &&
                t.widget<RawImage>(raw).image != previous;
          });
          return t.widget<RawImage>(raw).image!;
        }

        final initial = await receive();
        for (var i = 0; i < 4; i++) {
          position.jumpTo(1800);
          await t.pumpAndSettle();
          expect(
            find.byType(DashboardImage, skipOffstage: false),
            findsNothing,
          );
          position.jumpTo(0);
          await t.pump();
          expect(t.widget<RawImage>(raw).image, same(initial));
          expect(client.requests, 1);
        }
        // Trigger the action without a tap ripple keeping the row alive.
        final refresh = find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Refresh snapshot',
        );
        t.widget<IconButton>(refresh).onPressed!();
        await t.pump(const Duration(milliseconds: 250));
        expect(t.widget<RawImage>(raw).image, same(initial));
        expect(initial.debugDisposed, isFalse);
        position.jumpTo(1800);
        await t.pump();
        expect(find.byType(DashboardImage, skipOffstage: false), findsNothing);
        position.jumpTo(0);
        await t.pump();
        expect(t.widget<RawImage>(raw).image, same(initial));
        expect(client.requests, 2);
        final refreshed = await receive(previous: initial);
        expect(refreshed, isNot(same(initial)));
        expect(initial.debugDisposed, isTrue);
        position.jumpTo(1800);
        await t.pumpAndSettle();
        t.binding.handleMemoryPressure();
        position.jumpTo(0);
        await t.pump();
        expect(client.requests, 3);
        // Return before the replacement download has finished.
        position.jumpTo(1800);
        await t.pump();
        expect(find.byType(DashboardImage, skipOffstage: false), findsNothing);
        position.jumpTo(0);
        await t.pump();
        expect(client.requests, 3);
        final last = await receive();
        position.jumpTo(1800);
        await t.pumpAndSettle();
        expect(last.debugDisposed, isFalse);
        client.close();
        await t.pumpAndSettle();
        expect(last.debugDisposed, isTrue);
      },
    );
  }

  testWidgets(
    'evict old stills before downscaling, isolate revisions and dispose the cache',
    (t) async {
      final client = _Pictures()..data = (await t.runAsync(_png))!;
      addTearDown(client.close);
      final cache = DashboardImageCache(client);
      addTearDown(cache.dispose);
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final raw = find.byType(RawImage);
      Future<void> show(int index, {int revision = 0, bool hit = false}) async {
        final before = client.requests;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DashboardImage(
                client: client,
                cache: cache,
                source: '/local/$index.png',
                revision: revision,
              ),
            ),
          ),
        );
        expect(client.requests, before + (hit ? 0 : 1));
        if (!hit) await _wait(t, () => raw.evaluate().isNotEmpty);
        expect(t.widget<RawImage>(raw).image!.width, 1280);
        await t.pumpWidget(const SizedBox());
      }

      for (var i = 0; i < 8; i++) {
        await show(i);
      }
      await show(7, hit: true);
      await show(0);
      await show(7, revision: 1);
      cache.dispose();
      await show(7, revision: 1);
    },
  );

  testWidgets('physical preview width and larger zoom from one camera frame', (
    t,
  ) async {
    final client = _Pictures()..data = (await t.runAsync(_png))!;
    addTearDown(client.close);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 160,
            child: DashboardImage(
              client: client,
              source: '/local/frame.png',
              snapshot: true,
            ),
          ),
        ),
      ),
    );
    final raw = find.byType(RawImage);
    await _wait(t, () => raw.evaluate().isNotEmpty);
    expect(t.widget<RawImage>(raw).image!.width, 320);
    await t.tap(find.byTooltip('View image'));
    await t.pumpAndSettle();
    final zoom = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: raw,
    );
    await _wait(t, () => t.widget<RawImage>(zoom).image!.width == 1280);
    expect(client.requests, 1);
    await t.tap(find.byTooltip('Close image'));
    await t.pumpAndSettle();
    expect(t.widget<RawImage>(raw).image!.width, 320);
  });

  testWidgets('concurrent stills share and return the pixel budget', (t) async {
    final client = _Pictures()..data = (await t.runAsync(_png))!;
    addTearDown(client.close);
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final raw = find.byType(RawImage);
    Future<void> show(int count) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (var i = 0; i < count; i++)
                    DashboardImage(client: client, source: '/local/$i.png'),
                ],
              ),
            ),
          ),
        ),
      );
      await _wait(t, () => raw.evaluate().length == count);
    }

    await show(9);
    final pixels = t
        .widgetList<RawImage>(raw)
        .map((w) => w.image!)
        .fold<int>(0, (sum, image) => sum + image.width * image.height);
    expect(pixels * 4, lessThanOrEqualTo(24 * 1024 * 1024));
    await t.pumpWidget(const SizedBox());
    await show(1);
    expect(t.widget<RawImage>(raw).image!.width, 1280);
  });

  testWidgets(
    'visibility and auto-entities move an unrelated section without rebuilding its tiles',
    (t) async {
      final client = panel();
      addTearDown(client.close);
      await mount(t, client, {
        'views': [
          {
            'type': 'sections',
            'badges': ['sensor.fresh'],
            'sections': [
              {
                'cards': [
                  {
                    'type': 'vertical-stack',
                    'cards': [
                      {
                        'type': 'heading',
                        'heading': 'Conditional',
                        'visibility': [
                          {'entity': 'light.wall', 'state': 'on'},
                        ],
                      },
                    ],
                  },
                  {
                    'type': 'custom:auto-entities',
                    'show_empty': false,
                    'filter': {
                      'include': [
                        {'entity_id': 'light.desk', 'state': 'on'},
                      ],
                    },
                  },
                  {
                    'type': 'tile',
                    'entity': 'light.ceiling',
                    'features': [
                      {'type': 'light-brightness'},
                    ],
                  },
                ],
              },
              {
                'cards': [
                  {'type': 'tile', 'entity': 'sensor.temp'},
                ],
              },
            ],
          },
        ],
      });
      final tile = find.byWidgetPredicate(
        (w) => w is EntityCard && w.spec.id == 'sensor.temp',
      );
      final original = t.widget<EntityCard>(tile);
      final slider = t.state(find.byType(Slider));
      final y = t.getTopLeft(tile).dy;
      Future<void> change(String id, String value) async {
        client.store.apply({
          'c': {
            id: {
              '+': {'s': value},
            },
          },
        });
        await t.pump();
        expect(t.widget<EntityCard>(tile), same(original));
        expect(t.state(find.byType(Slider)), same(slider));
      }

      await change('light.wall', 'off');
      expect(find.text('Conditional'), findsNothing);
      expect(t.getTopLeft(tile).dy, lessThan(y));
      await change('light.desk', 'on');
      expect(find.text('Reading lamp'), findsOneWidget);
      expect(t.getTopLeft(tile).dy, greaterThan(y));
      client.store.apply({
        'a': {'sensor.fresh': state('499', 'Fresh')},
      });
      await t.pump();
      expect(find.textContaining('499'), findsOneWidget);
      expect(t.widget<EntityCard>(tile), same(original));
      client.store.apply({
        'r': ['sensor.fresh', 'light.desk'],
      });
      await t.pump();
      expect(find.textContaining('499'), findsNothing);
      expect(find.text('Reading lamp'), findsNothing);
      expect(t.widget<EntityCard>(tile), same(original));
      await change('sensor.temp', '29');
      expect(find.textContaining('29'), findsOneWidget);
    },
  );

  testWidgets(
    'Home ordering follows device class, membership and registry while away',
    (t) async {
      final client = TestClient();
      addTearDown(client.close);
      final home = Dashboard('home', 'home', null);
      final away = Dashboard('lovelace', 'lovelace', {
        'views': [
          {'cards': []},
        ],
      });
      Future<void> show(Dashboard page) async {
        await t.pumpWidget(
          MaterialApp(
            home: HomePage(
              client: client,
              dashboard: page,
              readOnly: true,
              logout: () {},
              reload: (_) async {},
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      List<String> sensors() => t
          .widgetList<EntityCard>(find.byType(EntityCard))
          .map((w) => w.spec.id)
          .where((id) => id.startsWith('sensor.'))
          .toList();
      client.store.apply({
        'a': {'sensor.a': state('10', 'A')},
      });
      await show(home);
      expect(sensors(), ['sensor.a', 'sensor.other']);
      await show(away);
      client.store.apply({
        'c': {
          'sensor.other': {
            '+': {
              'a': {'device_class': 'temperature'},
            },
          },
        },
      });
      await show(home);
      expect(sensors(), ['sensor.other', 'sensor.a']);
      await show(away);
      client.store.apply({
        'r': ['sensor.a'],
        'a': {'sensor.z': state('1', 'Z')},
      });
      await show(home);
      expect(sensors(), ['sensor.other', 'sensor.z']);
      await show(away);
      client.registry = RegistryStore.from({
        'config/entity_registry/list_for_display': {
          'entities': [
            <String, dynamic>{'ei': 'sensor.z', 'hb': true},
          ],
        },
      });
      client.onRegistry!();
      await show(home);
      expect(sensors(), ['sensor.other']);
    },
  );
}
