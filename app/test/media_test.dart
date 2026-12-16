import 'dart:convert';
import 'dart:typed_data';

import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/ui/dashboard_image.dart';
import 'package:dashboard_companion/ui/media_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'auto_entities_test.dart' show dashboard;
import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, state;

const player = 'media_player.kitchen';
const media = {'type': 'media-control', 'entity': player};
const artwork = '/api/media_player_proxy/media_player.kitchen?cache=track';
const features = 1 | 4 | 8 | 16 | 32 | 16384;
const mediaSection = {
  'views': [
    {
      'type': 'sections',
      'sections': [
        {
          'cards': [media],
        },
      ],
    },
  ],
};

class _Client extends TestClient {
  final sent = <(String, String, Json)>[];
  final requests = <String>[];
  Uint8List? bytes;

  _Client() {
    store.apply({
      'a': {
        player: state('playing', 'Kitchen', {
          'media_title': 'A long song title for a narrow panel',
          'media_artist': 'Artist',
          'media_album_name': 'Album',
          'entity_picture': 'https://example.org/album.png',
          'entity_picture_local': artwork,
          'volume_level': .42,
          'is_volume_muted': false,
          'supported_features': features,
        }),
        'image.garden': state('today', 'Garden', {
          'entity_picture': '/api/image_proxy/image.garden',
        }),
        'camera.door': state('idle', 'Door'),
      },
    });
  }

  @override
  Future<void> call(String id, String service, Json data) async {
    sent.add((id, service, data));
  }

  @override
  Future<Uint8List> loadImage(String source) async {
    requests.add(source);
    if (bytes == null) throw const FormatException();
    return bytes!;
  }
}

void main() {
  test(
    'media commands require playback state, capability and exact payload',
    () {
      bool allows(
        String stateName,
        int mask,
        String service, [
        Json data = const {},
      ]) => allowedService(
        player,
        Entity.decode(
          state(stateName, 'Kitchen', {'supported_features': mask}),
        ),
        service,
        data,
      );
      expect(allows('playing', 1, 'media_pause'), isTrue);
      expect(allows('paused', 1, 'media_pause'), isFalse);
      expect(allows('playing', 0, 'media_pause'), isFalse);
      expect(allows('idle', 16384, 'media_play'), isTrue);
      expect(allows('idle', 512, 'media_play'), isFalse);
      expect(allows('playing', 16, 'media_next_track'), isFalse);
      expect(allows('playing', 1024, 'volume_up'), isTrue);
      expect(allows('playing', 4096, 'media_stop'), isTrue);
      for (final s in ['unavailable', 'unknown', 'off']) {
        expect(allows(s, features, 'media_play'), isFalse);
      }
      for (final v in [-1, 1.01, '0.5', double.nan, double.infinity]) {
        expect(
          allows('playing', 4, 'volume_set', {'volume_level': v}),
          isFalse,
        );
      }
      expect(
        allows('playing', 8, 'volume_mute', {'is_volume_muted': 1}),
        isFalse,
      );
      expect(
        allows('playing', 4, 'volume_set', {
          'volume_level': .5,
          'entity_id': 'all',
        }),
        isFalse,
      );
      expect(
        CardNormalizer().normalize({
          'type': 'media-control',
          'entity': 'light.desk',
        }, 'test').kind,
        'placeholder',
      );
    },
  );

  for (final kind in ['media-control', 'custom:mini-media-player']) {
    testWidgets('$kind uses live standard controls and local artwork', (
      t,
    ) async {
      final client = _Client();
      await mount(t, client, dashboard({...media, 'type': kind}));
      expect(find.byType(MediaPlayer), findsOneWidget);
      expect(find.text('Artist · Album'), findsOneWidget);
      expect(find.textContaining('A long song'), findsOneWidget);
      expect(client.requests, [artwork]);
      for (final action in ['Previous track', 'Next track', 'Pause', 'Mute']) {
        await t.tap(find.byTooltip(action));
        await t.pumpAndSettle();
      }
      expect(client.sent.map((c) => c.$1).toSet(), {player});
      expect(client.sent.map((c) => c.$2), [
        'media_previous_track',
        'media_next_track',
        'media_pause',
        'volume_mute',
      ]);
      expect(client.sent.last.$3, {'is_volume_muted': true});
      expect(find.byType(Slider), findsNothing);
      for (final (label, level) in [('Volume down', .37), ('Volume up', .42)]) {
        await t.tap(find.byTooltip(label));
        await t.pumpAndSettle();
        expect(client.sent.last.$2, 'volume_set');
        expect(client.sent.last.$3, {'volume_level': level});
        client.store.apply({
          'c': {
            player: {
              '+': {
                'a': {'volume_level': level},
              },
            },
          },
        });
        await t.pump();
      }
      client.store.apply({
        'c': {
          player: {
            '+': {
              's': 'paused',
              'a': {'media_title': 'Next song', 'is_volume_muted': true},
            },
          },
        },
      });
      await t.pumpAndSettle();
      expect(find.text('Next song'), findsOneWidget);
      expect(find.byTooltip('Pause'), findsNothing);
      expect(find.byTooltip('Unmute'), findsOneWidget);
      await t.tap(find.byTooltip('Play'));
      await t.pumpAndSettle();
      expect(client.sent.last.$2, 'media_play');
      expect(client.requests, [artwork]);
      client.close();
      await t.pumpAndSettle();
      expect(find.byTooltip('Play'), findsNothing);
      expect(find.byTooltip('Volume up'), findsNothing);
      expect(find.byType(Slider), findsNothing);
      expect(find.text('Next song'), findsOneWidget);
    });
  }

  testWidgets(
    'narrow read-only player and sheet have metadata without controls',
    (t) async {
      final client = _Client();
      await mount(
        t,
        client,
        dashboard({
          'type': 'grid',
          'columns': 3,
          'read_only': true,
          'cards': [media],
        }),
        size: const Size(360, 800),
      );
      expect(find.byTooltip('Pause'), findsNothing);
      expect(find.byTooltip('Volume down'), findsNothing);
      expect(find.byType(Slider), findsNothing);
      await t.tap(find.text('Kitchen'));
      await t.pumpAndSettle();
      expect(find.text('Read-only'), findsOneWidget);
      expect(find.text('Artist · Album'), findsNWidgets(2));
      expect(find.byTooltip('Pause'), findsNothing);
      expect(client.sent, isEmpty);
    },
  );

  testWidgets(
    'playback tiles honour controls and only expose supported actions',
    (t) async {
      final client = _Client();
      await mount(
        t,
        client,
        dashboard({
          'type': 'tile',
          'entity': player,
          'features': [
            {
              'type': 'media-player-playback',
              'controls': ['media_play_pause', 'volume_up'],
            },
          ],
        }),
      );
      expect(find.byTooltip('Next track'), findsNothing);
      expect(find.byTooltip('Volume up'), findsNothing);
      await t.tap(find.byTooltip('Pause'));
      expect(client.sent.single.$2, 'media_pause');
      await t.tap(find.text('Kitchen'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Next track'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
    },
  );

  testWidgets('player moves controls beside the track only on wide cards', (
    t,
  ) async {
    final client = _Client();
    await mount(t, client, mediaSection, size: const Size(640, 800));
    final cover = find.byType(DashboardImage);
    final pause = find.byTooltip('Pause');
    final volume = find.byTooltip('Volume up');
    final track = find.textContaining('A long song');
    expect(t.getCenter(pause).dy, t.getCenter(cover).dy);
    expect(t.getCenter(volume).dy, t.getCenter(cover).dy);
    expect(
      t.getRect(track).right,
      lessThan(t.getRect(find.byTooltip('Previous track')).left),
    );
    expect(t.getRect(pause).right, lessThan(t.getRect(volume).left));

    t.view.physicalSize = const Size(393, 800);
    await t.pumpAndSettle();
    expect(t.getRect(pause).top, greaterThan(t.getRect(cover).bottom));
    expect(t.getCenter(volume).dy, t.getCenter(pause).dy);
    expect(client.requests, [artwork]);
  });

  testWidgets('Poco width keeps playback and native volume steps on one line', (
    t,
  ) async {
    final client = _Client();
    client.store.apply({
      'a': {
        player: state('idle', 'Office + home', {
          'supported_features': 7796287,
          'volume_level': .14,
        }),
      },
    });
    await mount(t, client, dashboard(media), size: const Size(393, 817));
    final y = t.getCenter(find.byTooltip('Play')).dy;
    expect(find.text('14%'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    for (final label in ['Volume down', 'Volume up']) {
      expect(t.getCenter(find.byTooltip(label)).dy, y);
      await t.tap(find.byTooltip(label));
      await t.pumpAndSettle();
    }
    expect(client.sent.map((c) => c.$2), ['volume_down', 'volume_up']);
    expect(client.sent.every((c) => c.$3.isEmpty), isTrue);
    await t.tap(find.text('Office + home'));
    await t.pumpAndSettle();
    final slider = t.widget<Slider>(find.byType(Slider));
    expect(slider.value, closeTo(14, .001));
    slider.onChangeEnd!(68);
    await t.pumpAndSettle();
    expect(client.sent.last.$2, 'volume_set');
    expect(client.sent.last.$3, {'volume_level': .68});
  });

  testWidgets('absolute volume buttons clamp at both ends', (t) async {
    final client = _Client();
    await mount(t, client, dashboard(media));
    for (final (level, button, target) in [
      (.02, 'Volume down', 0.0),
      (.98, 'Volume up', 1.0),
    ]) {
      client.store.apply({
        'c': {
          player: {
            '+': {
              'a': {'volume_level': level},
            },
          },
        },
      });
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(button));
      await t.pumpAndSettle();
      expect(client.sent.last.$3, {'volume_level': target});
    }
  });

  testWidgets('a small grid wraps the volume buttons as a group', (t) async {
    final client = _Client();
    await mount(
      t,
      client,
      dashboard({
        'type': 'grid',
        'columns': 3,
        'cards': [media, media, media],
      }),
      size: const Size(360, 800),
    );
    final down = t.getCenter(find.byTooltip('Volume down').first);
    final up = t.getCenter(find.byTooltip('Volume up').first);
    expect(down.dy, up.dy);
    expect(down.dy, greaterThan(t.getCenter(find.byTooltip('Pause').first).dy));
    expect(find.byType(Slider), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('registry updates during playback keep the scrolled page still', (
    t,
  ) async {
    final client = _Client();
    addTearDown(client.close);
    await mount(t, client, {
      'views': [
        {
          'type': 'sections',
          'sections': [
            {
              'cards': [
                for (var i = 0; i < 22; i++)
                  {'type': 'heading', 'heading': 'Row $i'},
                media,
              ],
            },
          ],
        },
      ],
    }, size: const Size(393, 817));
    await t.scrollUntilVisible(find.byTooltip('Pause'), 200);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await t.pumpAndSettle();
    final row = t.getTopLeft(find.text('Row 21'));
    final card = t.getRect(find.byType(MediaPlayer));
    final button = t.getCenter(find.byTooltip('Pause'));
    expect(button.dy, lessThan(817));

    client.invalidated.add('entity_registry_updated');
    client.onInvalidated!();
    client.store.apply({
      'c': {
        player: {
          '+': {'s': 'idle'},
        },
      },
    });
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Row 21')), row);
    expect(find.text('Updating…'), findsOneWidget);
    expect(t.getRect(find.byType(MediaPlayer)), card);
    expect(t.getCenter(find.byTooltip('Play')), button);
    expect(client.canWrite, isFalse);
    await t.tapAt(button);
    await t.pumpAndSettle();
    expect(client.sent, isEmpty);
    expect(find.byType(SnackBar), findsNothing);

    client.invalidated.clear();
    client.onRegistry!();
    await t.pumpAndSettle();
    expect(find.text('Live'), findsOneWidget);
    expect(t.getTopLeft(find.text('Row 21')), row);
    expect(t.getRect(find.byType(MediaPlayer)), card);
    expect(t.getCenter(find.byTooltip('Play')), button);
    await t.tapAt(button);
    await t.pumpAndSettle();
    expect(client.sent.single.$2, 'media_play');
  });

  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  Future<void> waitForImage(WidgetTester t, {RawImage? replacing}) async {
    final raw = find.byType(RawImage);
    for (var i = 0; i < 50; i++) {
      if (replacing != null) expect(raw, findsOneWidget);
      if (raw.evaluate().isNotEmpty &&
          t.widget<RawImage>(raw).image != replacing?.image) {
        break;
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    expect(t.widget<RawImage>(raw).image, isNot(same(replacing?.image)));
  }

  for (final size in [const Size(393, 800), const Size(640, 480)]) {
    testWidgets('play and pause keep the same track and layout at $size', (
      t,
    ) async {
      final client = _Client()..bytes = png;
      addTearDown(client.close);
      await mount(t, client, mediaSection, size: size);
      await waitForImage(t);
      final original = client.store[player]!.attributes;
      final image = t.widget<RawImage>(find.byType(RawImage)).image;
      final card = t.getRect(find.byType(MediaPlayer));
      final button = t.getRect(find.byTooltip('Pause'));
      final volume = t.getRect(find.byTooltip('Volume up'));
      Future<void> update(String playback, Json attrs, String action) async {
        client.store.apply({
          'a': {player: state(playback, 'Kitchen', attrs)},
        });
        await t.pump();
        await t.pump(const Duration(milliseconds: 150));
        expect(t.getRect(find.byType(MediaPlayer)), card);
        expect(t.getRect(find.byTooltip(action)), button);
        expect(t.getRect(find.byTooltip('Volume up')), volume);
      }

      const empty = {
        'supported_features': features,
        'volume_level': .42,
        'is_volume_muted': false,
      };
      await t.tap(find.byTooltip('Pause'));
      await update('idle', {
        ...empty,
        'supported_features': features & ~(16 | 32),
      }, 'Play');
      expect(find.byTooltip('Previous track'), findsNothing);
      expect(find.text('Artist · Album'), findsOneWidget);
      await update('paused', {
        ...empty,
        'media_title': original['media_title'],
      }, 'Play');
      expect(t.widget<RawImage>(find.byType(RawImage)).image, same(image));
      await t.tap(find.byTooltip('Play'));
      await update('buffering', {
        ...original,
        'media_title': 'Connecting',
        'entity_picture_local': '/local/temporary.png',
      }, 'Pause');
      expect(find.text('Connecting'), findsNothing);
      await update('playing', {
        ...original,
        'entity_picture_local': '/local/temporary.png',
      }, 'Pause');
      await update('playing', original, 'Pause');
      await t.pump(const Duration(seconds: 3));
      expect(t.widget<RawImage>(find.byType(RawImage)).image, same(image));
      expect(client.requests, [artwork]);
      expect(client.sent.map((c) => c.$2), ['media_pause', 'media_play']);

      await update('idle', empty, 'Play');
      await t.pump(const Duration(seconds: 3));
      expect(find.text('Artist · Album'), findsNothing);
      expect(find.byType(RawImage), findsNothing);
      expect(t.getRect(find.byType(MediaPlayer)), card);
      expect(t.getRect(find.byTooltip('Play')), button);
      await update('playing', {...empty, 'media_title': 'New song'}, 'Pause');
      expect(find.text('New song'), findsOneWidget);
    });
  }

  testWidgets(
    'a new content ID or unavailable player clears retained metadata',
    (t) async {
      final client = _Client();
      addTearDown(client.close);
      Future<void> update(String playback, Json attrs) async {
        client.store.apply({
          'a': {player: state(playback, 'Kitchen', attrs)},
        });
        await t.pump();
      }

      await mount(t, client, dashboard(media));
      final card = t.getRect(find.byType(MediaPlayer));
      await update('playing', {
        ...client.store[player]!.attributes,
        'media_content_id': 'a',
      });
      await update('paused', {});
      expect(t.getRect(find.byType(MediaPlayer)), card);
      expect(find.byTooltip('Play'), findsNothing);
      expect(find.byTooltip('Volume up'), findsNothing);
      expect(find.text('Artist · Album'), findsOneWidget);
      await update('buffering', {
        'media_content_id': 'b',
        'media_title': 'Next',
      });
      expect(find.text('Next'), findsOneWidget);
      expect(find.text('Artist · Album'), findsNothing);
      await update('paused', {});
      expect(find.text('Next'), findsOneWidget);
      await update('unavailable', {});
      expect(find.text('Next'), findsNothing);
      expect(find.byType(DashboardImage), findsNothing);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('camera snapshots refresh on demand without polling', (t) async {
    final client = _Client()..bytes = png;
    await mount(
      t,
      client,
      dashboard({'type': 'picture-entity', 'entity': 'camera.door'}),
    );
    await waitForImage(t);
    await t.pump(const Duration(minutes: 2));
    expect(client.requests, ['/api/camera_proxy/camera.door']);
    final initial = t.widget<RawImage>(find.byType(RawImage));
    await t.tap(find.byTooltip('Refresh snapshot'));
    await t.pump();
    await waitForImage(t, replacing: initial);
    expect(client.requests, [
      '/api/camera_proxy/camera.door',
      '/api/camera_proxy/camera.door',
    ]);
  });

  testWidgets('failed refresh keeps the snapshot until retry succeeds', (
    t,
  ) async {
    final client = _Client()..bytes = png;
    addTearDown(client.close);
    await mount(
      t,
      client,
      dashboard({'type': 'picture-entity', 'entity': 'camera.door'}),
    );
    await waitForImage(t);
    final raw = find.byType(RawImage);
    final initial = t.widget<RawImage>(raw);
    client.bytes = null;
    await t.tap(find.byTooltip('Refresh snapshot'));
    await t.pumpAndSettle();
    expect(t.widget<RawImage>(raw).image, same(initial.image));
    expect(initial.image!.debugDisposed, isFalse);

    client.bytes = png;
    await t.tap(find.byTooltip('Refresh failed. Retry'));
    await waitForImage(t, replacing: initial);
    expect(initial.image!.debugDisposed, isTrue);
    expect(find.byTooltip('Refresh snapshot'), findsOneWidget);
    expect(client.requests, hasLength(3));
  });

  for (final action in [false, true]) {
    testWidgets(
      'zoom shows the decoded still and respects tap override=$action',
      (t) async {
        final client = _Client()..bytes = png;
        await mount(
          t,
          client,
          dashboard({
            'type': 'picture',
            'image': '/local/photo.png',
            if (action)
              'tap_action': {'action': 'more-info', 'entity': 'light.desk'},
          }),
        );
        await waitForImage(t);
        await t.tap(find.byType(RawImage));
        await t.pumpAndSettle();
        if (action) {
          expect(find.text('Reading lamp'), findsOneWidget);
          expect(find.byType(InteractiveViewer), findsNothing);
          await t.tap(find.byTooltip('Close'));
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('View image'));
          await t.pumpAndSettle();
        }
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await t.tap(find.byTooltip('Close image'));
        await t.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsNothing);
        expect(client.requests, ['/local/photo.png']);
      },
    );
  }

  testWidgets(
    'state images change with the entity, with a safe fallback and retry',
    (t) async {
      final client = _Client();
      await mount(
        t,
        client,
        dashboard({
          'type': 'picture-entity',
          'entity': 'light.desk',
          'image': '/local/lamp.png',
          'state_image': {'on': '/local/lit.png'},
        }),
      );
      expect(client.requests, ['/local/lamp.png']);
      expect(find.text('Reading lamp'), findsOneWidget);
      client.bytes = png;
      await t.tap(find.byTooltip('Image unavailable. Retry'));
      await waitForImage(t);
      client.bytes = null;
      client.store.apply({
        'c': {
          'light.desk': {
            '+': {'s': 'on'},
          },
        },
      });
      await t.pumpAndSettle();
      expect(find.byType(RawImage), findsNothing);
      expect(client.requests, [
        '/local/lamp.png',
        '/local/lamp.png',
        '/local/lit.png',
      ]);
      expect(client.sent, isEmpty);
    },
  );

  testWidgets(
    'picture glance uses still camera and read-only rows, image state refreshes',
    (t) async {
      final client = _Client();
      await mount(
        t,
        client,
        dashboard({
          'type': 'vertical-stack',
          'cards': [
            {
              'type': 'picture-glance',
              'camera_image': 'camera.door',
              'camera_view': 'live',
              'entities': ['light.desk'],
            },
            {'type': 'picture-entity', 'entity': 'image.garden'},
          ],
        }),
      );
      expect(client.requests, [
        '/api/camera_proxy/camera.door',
        '/api/image_proxy/image.garden',
      ]);
      expect(find.byType(Switch), findsNothing);
      client.store.apply({
        'c': {
          'image.garden': {
            '+': {'s': 'tomorrow'},
          },
        },
      });
      await t.pumpAndSettle();
      expect(client.requests.last, '/api/image_proxy/image.garden');
      expect(client.requests, hasLength(3));
      client.registry.entities['camera.door'] = {'hb': true};
      client.onRegistry!();
      await t.pumpAndSettle();
      expect(find.byType(DashboardImage), findsOneWidget);
    },
  );
}
