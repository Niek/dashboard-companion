import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/inventory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'redacted HA storage includes nested cards and alternative branches',
    () {
      final configs = jsonDecode(
        File('test/fixtures/lovelace-2026.12.2.json').readAsStringSync(),
      ) as List;
      final inventory = Inventory();
      for (final config in configs.cast<Json>()) {
        inventory.add(config);
      }
      final report = inventory.report();
      expect(report['dashboards'], 5);
      expect(report['totalCards'], 325);
      final baseline = jsonDecode(
        File('test/fixtures/inventory.json').readAsStringSync(),
      );
      expect({...report}..remove('support'), baseline);
      expect(
        (report['support'] as Json).values.cast<int>().reduce((a, b) => a + b),
        325,
      );
      expect(report['nesting'], {'depth_1': 219, 'depth_2': 102, 'depth_3': 4});
      expect(report['cards']['markdown'], 27);
      expect(report['cards']['tile'], 110);
      expect(report['features']['cover-position'], 28);
      expect(report['conditions'], {'state': 7, 'numeric_state': 3});
      expect(report['strategies'], {'areas': 1, 'map': 1});
      expect(report['gestures']['icon_tap_action'], 19);
      expect(report['actions']['perform-action'], 28);
    },
  );

  test('ignore action data and never echo raw labels or URLs', () {
    final inventory = Inventory()
      ..add({
        'data': {
          'config': {
            'views': [
              {
                'cards': [
                  {
                    'type': 'tile',
                    'entity': 'sensor.private',
                    'name': 'private',
                    'tap_action': {
                      'action': 'perform-action',
                      'data': {
                        'cards': [
                          {'type': 'private'},
                        ],
                      },
                    },
                    'features': [
                      {'type': 'https://private'},
                    ],
                  },
                ],
              },
            ],
          },
        },
      });
    expect(inventory.cards, 1);
    expect(jsonEncode(inventory.report()), isNot(contains('private')));
  });
}
