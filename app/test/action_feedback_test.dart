import 'dart:async';

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'auto_entities_test.dart' show dashboard;
import 'climate_test.dart' show ac, acTile, temperature;
import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, state;
import 'media_test.dart' show player, media, features;

const lamp = 'light.desk';
const tile = {
  'type': 'tile',
  'entity': lamp,
  'features': [
    {'type': 'toggle'},
  ],
};

class _Client extends TestClient {
  final sent = <(String, Json)>[];
  late final reply = Completer<void>();

  @override
  Future<void> call(String id, String service, Json data) {
    sent.add((service, data));
    return reply.future;
  }

  @override
  Future<void> perform(String action, Json? target, Json? data) =>
      call('', action, data ?? {});

  void update(String id, String value, [Json attrs = const {}]) {
    store.apply({
      'c': {
        id: {
          '+': {'s': value, 'a': attrs},
        },
      },
    });
  }
}

void main() {
  late _Client client;
  setUp(() => client = _Client());
  tearDown(() => client.close());

  testWidgets(
    'one tap updates every switch, but never the feed or visibility',
    (t) async {
      await mount(t, client, {
        'views': [
          {
            'cards': [
              tile,
              tile,
              {
                'type': 'tile',
                'entity': 'sensor.other',
                'name': 'Conditional',
                'visibility': [
                  {'condition': 'state', 'entity': lamp, 'state': 'on'},
                ],
              },
            ],
          },
        ],
      });
      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(2));
      await t.tap(switches.first);
      await t.pump();
      expect(t.widgetList<Switch>(switches).every((s) => s.value), isTrue);
      expect(client.store[lamp]!.state, 'off');
      expect(find.text('Conditional'), findsNothing);
      await t.tap(switches.last);
      client.reply.complete();
      await t.pump();
      client.update(lamp, 'off', {'unrelated': 1});
      await t.pump(const Duration(milliseconds: 299));
      expect(find.byIcon(Icons.hourglass_top), findsNothing);
      await t.pump(const Duration(milliseconds: 1));
      expect(find.byIcon(Icons.hourglass_top), findsNWidgets(2));
      await t.tap(find.byTooltip('Toggle Reading lamp').first);
      expect(client.sent, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
      client.update(lamp, 'on');
      await t.pumpAndSettle();
      expect(find.text('Conditional'), findsOneWidget);
      expect(find.byIcon(Icons.hourglass_top), findsNothing);
      await t.tap(switches.first);
      await t.pump();
      expect(client.sent, hasLength(2));
      expect(t.widgetList<Switch>(switches).any((s) => s.value), isFalse);
    },
  );

  for (final failure in ['rejected', 'unconfirmed', 'disconnect']) {
    testWidgets('switch rolls back after $failure without replay', (t) async {
      await mount(t, client, dashboard(tile));
      final toggle = find.byType(Switch);
      await t.tap(toggle);
      await t.pump();
      expect(t.widget<Switch>(toggle).value, isTrue);
      if (failure == 'rejected') {
        client.reply.completeError(const HaFailure('Denied'));
      } else {
        client.reply.complete();
      }
      await t.pump();
      if (failure == 'disconnect') client.close();
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(find.byIcon(Icons.hourglass_top), findsNothing);
      if (failure == 'disconnect') {
        expect(toggle, findsNothing);
        expect(find.byType(SnackBar), findsNothing);
      } else {
        expect(t.widget<Switch>(toggle).value, isFalse);
        expect(find.byType(SnackBar), findsOneWidget);
      }
      expect(client.sent, hasLength(1));
    });
  }

  testWidgets(
    'playback flips immediately, mute and volume remain independent',
    (t) async {
      client.store.apply({
        'a': {
          player: state('playing', 'Music', {
            'supported_features': features,
            'volume_level': .4,
            'is_volume_muted': false,
          }),
        },
      });
      await mount(t, client, dashboard(media), size: const Size(393, 817));
      final location = t.getRect(find.byTooltip('Pause'));
      await t.tap(find.byTooltip('Pause'));
      await t.pump();
      expect(t.getRect(find.byTooltip('Play')), location);
      await t.tap(find.byTooltip('Play'));
      await t.tap(find.byTooltip('Mute'));
      await t.pump();
      expect(find.byTooltip('Unmute'), findsOneWidget);
      await t.tap(find.byTooltip('Volume up'));
      await t.pump();
      expect(client.sent.map((s) => s.$1), [
        'media_pause',
        'volume_mute',
        'volume_set',
      ]);
      client.update(player, 'paused', {
        'is_volume_muted': true,
        'volume_level': .45,
      });
      await t.pump();
      await t.tap(find.byTooltip('Play'));
      await t.pump();
      client.reply.complete();
      await t.pump();
      expect(find.byTooltip('Pause'), findsOneWidget);
      client.update(player, 'buffering');
      await t.pump(const Duration(seconds: 4));
      expect(find.byType(SnackBar), findsNothing);
      expect(client.sent.last.$1, 'media_play');
    },
  );

  testWidgets(
    'repeated adjustments accumulate and coalesce until acknowledged',
    (t) async {
      client.store.apply({
        'a': {ac: state('heat', 'Workshop', temperature)},
      });
      await mount(t, client, dashboard(acTile));
      for (final value in ['20.5°C', '21°C', '21.5°C']) {
        await t.tap(find.byTooltip('Increase target temperature'));
        await t.pump();
        expect(find.text(value), findsOneWidget);
      }
      expect(client.sent.single.$2['temperature'], 20.5);
      client.reply.complete();
      await t.pump();
      expect(client.sent.map((s) => s.$2['temperature']), [20.5, 21.5]);
      client.update(ac, 'heat', {'temperature': 20.5});
      await t.pump();
      expect(find.text('21.5°C'), findsOneWidget);
      client.update(ac, 'heat', {'temperature': 21.5});
      await t.pump(const Duration(seconds: 4));
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'configured service buttons suppress duplicates during dispatch',
    (t) async {
      await mount(
        t,
        client,
        dashboard({
          'type': 'button',
          'name': 'Run',
          'tap_action': {
            'action': 'perform-action',
            'perform_action': 'script.activate',
          },
        }),
      );
      await t.tap(find.text('Run'));
      await t.pump();
      expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
      await t.tap(find.text('Run'));
      expect(client.sent, hasLength(1));
      client.reply.complete();
      await t.pump();
      expect(find.byIcon(Icons.hourglass_top), findsNothing);
    },
  );

  testWidgets('timeout drops the preview but protects an outstanding write', (
    t,
  ) async {
    await mount(t, client, dashboard(tile));
    final toggle = find.byType(Switch);
    await t.tap(toggle);
    await t.pump(const Duration(seconds: 3));
    expect(t.widget<Switch>(toggle).value, isFalse);
    await t.tap(toggle);
    expect(client.sent, hasLength(1));
    client.reply.complete();
    await t.pump();
    expect(find.byIcon(Icons.hourglass_top), findsNothing);
    client.update(lamp, 'on');
    await t.pump();
    expect(t.widget<Switch>(toggle).value, isTrue);
  });

  testWidgets(
    'slider retains its target after release until the feed catches up',
    (t) async {
      client.update(lamp, 'on', {
        'brightness': 100,
        'supported_color_modes': ['brightness'],
      });
      await mount(
        t,
        client,
        dashboard({
          ...tile,
          'features': [
            {'type': 'light-brightness'},
          ],
        }),
      );
      Slider slider() => t.widget<Slider>(find.byType(Slider));
      slider().onChangeEnd!(180);
      client.reply.complete();
      await t.pumpAndSettle();
      expect(slider().value, 180);
      expect(client.store[lamp]!.attributes['brightness'], 100);
      client.update(lamp, 'on', {'brightness': 179});
      await t.pump(const Duration(seconds: 4));
      expect(slider().value, 179);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('an absolute volume change can come back to its starting value', (
    t,
  ) async {
    client.store.apply({
      'a': {
        player: state('playing', 'Music', {
          'supported_features': features,
          'volume_level': .4,
        }),
      },
    });
    await mount(t, client, dashboard(media));
    await t.tap(find.byTooltip('Volume down'));
    await t.pump();
    await t.tap(find.byTooltip('Volume up'));
    client.reply.complete();
    await t.pump();
    expect(client.sent.map((s) => s.$2['volume_level']), [.35, .4]);
    client.update(player, 'playing', {'volume_level': .35});
    await t.pump();
    expect(find.text('40%'), findsOneWidget);
    client.update(player, 'playing', {'volume_level': .4});
    await t.pump(const Duration(seconds: 4));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('changing dashboard cancels a queued adjustment', (t) async {
    client.store.apply({
      'a': {ac: state('heat', 'Workshop', temperature)},
    });
    final runner = ActionRunner(client, readOnly: false);
    Future<void> adjust(num temperature) => runner.run(
      CardSpec(ac),
      480,
      'set_temperature',
      data: {'temperature': temperature},
    );
    final first = adjust(21);
    final second = adjust(22);
    runner.retire();
    client.reply.complete();
    await Future.wait([first, second]);
    expect(client.sent, hasLength(1));
    expect(
      runner.feedback.display(ac, client.store[ac]!).attributes['temperature'],
      20,
    );
  });

  testWidgets('locks wait for real state and Stop interrupts cover movement', (
    t,
  ) async {
    const door = 'lock.front', blind = 'cover.side';
    client.store.apply({
      'a': {
        door: state('unlocked', 'Door'),
        blind: state('closed', 'Blind', {'supported_features': 11}),
      },
    });
    final runner = ActionRunner(client, readOnly: false);
    addTearDown(runner.retire);
    Entity shown(String id) => runner.feedback.display(id, client.store[id]!);
    final lock = runner.run(CardSpec(door), 480, 'lock', confirmed: true);
    expect(shown(door).state, 'unlocked');
    expect(runner.feedback.visible(door), isTrue);
    final open = runner.run(CardSpec(blind), 480, 'open_cover');
    expect(shown(blind).state, 'opening');
    final stop = runner.run(CardSpec(blind), 480, 'stop_cover');
    expect(client.sent.map((s) => s.$1), ['lock', 'open_cover', 'stop_cover']);
    client.reply.complete();
    await Future.wait([lock, open, stop]);
    client.update(door, 'locked');
    expect(runner.feedback.visible(door), isFalse);
    expect(shown(blind).state, 'closed');
  });
}
