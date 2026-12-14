import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, state;

const script = 'script.brighten';
const reload = 'script.reload';
const automation = 'automation.shutters';

class _Client extends TestClient {
  final sent = <(String, String)>[];

  @override
  Future<void> call(String id, String service, Json data) async {
    expect(data, isEmpty);
    sent.add((id, service));
  }

  void update(String id, String value) {
    store.apply({
      'c': {
        id: {
          '+': {'s': value},
        },
      },
    });
  }
}

void main() {
  late _Client client;
  setUp(() {
    client = _Client();
    client.store.apply({
      'a': {
        script: state('off', 'Brighten'),
        reload: state('off', 'Reload'),
        automation: state('on', 'Shutters'),
      },
    });
  });
  tearDown(() => client.close());

  Json badge(String id, String color) => {
    'type': 'entity',
    'entity': id,
    'show_state': false,
    'color': color,
    'tap_action': {'action': 'toggle'},
  };
  Finder card(String id) =>
      find.byWidgetPredicate((w) => w is EntityCard && w.spec.id == id);

  for (final mode in Brightness.values) {
    testWidgets('header toggles follow live state and colours in $mode', (
      t,
    ) async {
      await mount(t, client, {
        'views': [
          {
            'badges': [
              badge(script, 'yellow'),
              badge(reload, 'deep-purple'),
              badge(automation, 'indigo'),
            ],
          },
        ],
      }, mode: mode);
      Color? icon(String id) => t
          .widget<Icon>(
            find.descendant(of: card(id), matching: find.byType(Icon)),
          )
          .color;
      Color? surface() => t
          .widget<Material>(
            find
                .descendant(of: card(script), matching: find.byType(Material))
                .first,
          )
          .color;
      Future<void> tapBoth() async {
        client.sent.clear();
        for (final id in [script, automation]) {
          await t.tap(card(id));
          await t.pumpAndSettle();
        }
      }

      final idle = surface();
      final neutral = Theme.of(t.element(card(script)))
          .colorScheme
          .onSurfaceVariant;
      expect(icon(script), neutral);
      expect(icon(reload), neutral);
      expect(icon(automation), const Color(0xff3f51b5));
      await tapBoth();
      expect(client.sent, [(script, 'toggle'), (automation, 'toggle')]);
      expect(icon(script), neutral);
      client.update(script, 'on');
      client.update(automation, 'off');
      await t.pumpAndSettle();
      expect(icon(script), const Color(0xffffeb3b));
      expect(icon(reload), neutral);
      expect(surface(), idle);
      expect(icon(automation), neutral);
      await tapBoth();
      expect(client.sent, [(script, 'toggle'), (automation, 'toggle')]);
      client.update(script, 'off');
      client.update(reload, 'on');
      client.update(automation, 'on');
      await t.pumpAndSettle();
      expect(icon(script), neutral);
      expect(icon(reload), const Color(0xff6e41ab));
      expect(icon(automation), const Color(0xff3f51b5));
      client.update(reload, 'off');
      client.update(script, 'unavailable');
      client.update(automation, 'unknown');
      await t.pumpAndSettle();
      expect(surface(), idle);
      expect(icon(script), neutral);
      expect(icon(reload), neutral);
      await tapBoth();
      expect(client.sent, isEmpty);
    });
  }

  testWidgets('script toggle honours confirmation and Run still asks', (
    t,
  ) async {
    await mount(t, client, {
      'views': [
        {
          'badges': [
            {
              ...badge(script, 'deep-purple'),
              'tap_action': {'action': 'toggle', 'confirmation': true},
              'hold_action': {'action': 'more-info'},
            },
          ],
        },
      ],
    });
    await t.tap(card(script));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(client.sent, isEmpty);
    await t.longPress(card(script));
    await t.pumpAndSettle();
    await t.tap(find.text('Run'));
    await t.pumpAndSettle();
    expect(client.sent, isEmpty);
    await t.tap(find.text('Confirm'));
    await t.pumpAndSettle();
    expect(client.sent, [(script, 'turn_on')]);
  });

  testWidgets('automation details toggle enabled state without triggering', (
    t,
  ) async {
    await mount(t, client, {
      'views': [
        {
          'badges': [
            {
              ...badge(automation, 'red'),
              'hold_action': {'action': 'more-info'},
            },
          ],
        },
      ],
    });
    await t.longPress(card(automation));
    await t.pumpAndSettle();
    await t.tap(find.text('Enabled'));
    await t.pumpAndSettle();
    expect(client.sent, [(automation, 'toggle')]);
  });

  test(
    'toggle needs a writable dashboard, a binary state and no data',
    () async {
      final runner = ActionRunner(client, readOnly: true);
      for (final id in [script, automation]) {
        expect(CardSpec(id).tap(icon: true), Tap.info);
        expect(
          CardSpec(
            id,
            options: {
              'icon_tap_action': {'action': 'toggle'},
            },
          ).tap(icon: true),
          Tap.toggle,
        );
        expect(
          allowedService(id, client.store[id]!, 'toggle', {'x': 1}),
          isFalse,
        );
        await expectLater(
          runner.run(CardSpec(id), 480, 'toggle'),
          throwsException,
        );
        client.update(id, 'unknown');
        expect(allowedService(id, client.store[id]!, 'toggle', {}), isFalse);
      }
      expect(client.sent, isEmpty);
    },
  );
}
