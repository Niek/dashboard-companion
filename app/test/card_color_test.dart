import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/card_color.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/ui/cover_tile.dart';
import 'package:dashboard_companion/ui/entity_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lovelace_test.dart' show mount, panel, state;

void main() {
  test('Lovelace palette and CSS hex use ARGB internally', () {
    expect(cardColor('primary'), 0xff009ac7);
    expect(cardColor('accent'), 0xffff9800);
    expect(cardColor('disabled', dark: true), 0xff464646);
    expect(cardColor(' Deep-Purple '), 0xff6e41ab);
    expect(cardColor('#abc'), 0xffaabbcc);
    expect(cardColor('#abcd'), 0xddaabbcc);
    expect(cardColor('#93C47D'), 0xff93c47d);
    expect(cardColor('#12345678'), 0x78123456);
  });

  test('inventory only accepts supported colours on rendered icons', () {
    NormalizedCard tile(Object? color) => CardNormalizer().normalize({
      'type': 'tile',
      'entity': 'light.desk',
      'color': color,
    }, 'card');
    expect(tile('light-blue').support, Support.supported);
    for (final value in [
      null,
      42,
      [],
      '#12',
      '#+ac',
      '#12gg33',
      '{{ color }}',
      'var(--red-color)',
    ]) {
      expect(cardColor(value), isNull);
      expect(tile(value).omissions, contains('color'));
    }
    expect(
      CardNormalizer().normalize({
        'type': 'markdown',
        'content': 'Hi',
        'color': 'red',
      }, 'card').omissions,
      contains('color'),
    );
  });

  Finder card(String id) =>
      find.byWidgetPredicate((w) => w is EntityCard && w.spec.id == id);
  Color? icon(WidgetTester t, String id) => t
      .widget<Icon>(
        find.descendant(of: card(id), matching: find.byType(Icon)).first,
      )
      .color;

  for (final mode in Brightness.values) {
    testWidgets('live tile and feature colours in $mode', (t) async {
      final client = panel();
      addTearDown(client.close);
      Json tile(String id, String color, String feature) => {
        'type': 'tile',
        'entity': id,
        'color': color,
        'features': [
          {'type': feature},
        ],
      };
      await mount(t, client, {
        'views': [
          {
            'cards': [
              tile('light.wall', 'pink', 'toggle'),
              tile('light.ceiling', '#abc', 'light-brightness'),
              tile('cover.garden', 'indigo', 'cover-position'),
              {'type': 'tile', 'entity': 'light.desk', 'color': 'green'},
              {'type': 'tile', 'entity': 'sensor.temp', 'color': 'invalid'},
            ],
          },
        ],
      }, mode: mode);
      final neutral = Theme.of(t.element(card('light.wall')))
          .colorScheme
          .onSurfaceVariant;
      expect(icon(t, 'light.wall'), const Color(0xffe91e63));
      expect(
        t.widget<Switch>(find.byType(Switch)).activeTrackColor,
        icon(t, 'light.wall'),
      );
      expect(
        t.widget<Slider>(find.byType(Slider)).activeColor,
        const Color(0xffaabbcc),
      );
      expect(
        t.widget<CoverTile>(find.byType(CoverTile)).accent,
        const Color(0xff3f51b5),
      );
      expect(icon(t, 'light.desk'), neutral);
      expect(icon(t, 'sensor.temp'), neutral);

      client.store.apply({
        'c': {
          'light.wall': {
            '+': {'s': 'off'},
          },
          'light.desk': {
            '+': {'s': 'on'},
          },
          'light.ceiling': {
            '+': {'s': 'unavailable'},
          },
          'cover.garden': {
            '+': {
              's': 'closed',
              'a': {'current_position': 0},
            },
          },
        },
      });
      await t.pumpAndSettle();
      expect(icon(t, 'light.wall'), neutral);
      expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(icon(t, 'light.desk'), const Color(0xff4caf50));
      expect(icon(t, 'light.ceiling'), neutral);
      expect(t.widget<CoverTile>(find.byType(CoverTile)).accent, neutral);
      expect(client.calls, 0);
    });
  }

  testWidgets('badges, rows and shortcuts use their own colour', (t) async {
    final client = panel();
    addTearDown(client.close);
    client.store.apply({
      'a': {
        'button.test': state('unknown', 'Test'),
        'sensor.zero': state('0', 'Zero'),
      },
    });
    await mount(t, client, {
      'views': [
        {
          'badges': [
            {'type': 'entity', 'entity': 'sensor.zero', 'color': 'orange'},
            {
              'type': 'shortcut',
              'text': 'Evening',
              'color': 'indigo',
              'tap_action': {
                'action': 'perform-action',
                'perform_action': 'scene.turn_on',
                'confirmation': true,
              },
            },
            {
              'type': 'shortcut',
              'text': 'Hidden',
              'color': 'accent',
              'visibility': [
                {'condition': 'state', 'entity': 'light.desk', 'state': 'on'},
              ],
            },
          ],
          'cards': [
            {'type': 'tile', 'entity': 'button.test', 'color': 'green'},
            {
              'type': 'entities',
              'entities': [
                {'entity': 'sensor.power', 'color': 'primary'},
              ],
            },
          ],
        },
      ],
    });
    expect(icon(t, 'sensor.zero'), const Color(0xffff9800));
    expect(icon(t, 'button.test'), const Color(0xff4caf50));
    expect(icon(t, 'sensor.power'), const Color(0xff009ac7));
    expect(icon(t, ''), const Color(0xff3f51b5));
    expect(find.text('Hidden'), findsNothing);
    await t.tap(find.text('Evening'));
    await t.pumpAndSettle();
    expect(find.text('Confirm action'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(client.calls, 0);
  });
}
