import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/state/entity_store.dart';
import 'package:dashboard_companion/state/replay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('non-admin HA capture applies snapshot, merge, removal in order', () {
    final frames = jsonDecode(
      File('test/fixtures/ha-2027.1.0.dev0.json').readAsStringSync(),
    ) as List;
    final store = EntityStore();
    store.apply(frames[3]['event'] as Json, snapshot: true);
    final previous = store['sensor.sample']!;
    store.apply(frames[4]['event'] as Json);
    final current = store['sensor.sample']!;
    expect(current.state, '21');
    expect(current.attributes, {'new': 42, 'unit_of_measurement': '°C'});
    expect(previous.attributes['old'], true);
    expect(current.updated, current.changed);
    expect(current.context, {'id': 'context-2'});
    store.apply(frames[5]['event'] as Json);
    expect(store.length, 0);
  });

  test(
    'partial contexts and timestamps, atomic rejection, snapshot replacement',
    () {
      final store = EntityStore();
      const base = {
        's': 'off',
        'a': {'x': 1},
        'c': {'id': 'a', 'parent_id': 'p', 'user_id': 'u'},
        'lc': 1,
        'lu': 2,
      };
      store.apply({
        'a': {'one': base, 'two': base},
      }, snapshot: true);
      store.apply({
        'c': {
          'one': {
            '+': {
              'c': 'b',
              'lu': 3,
              'a': {'x': null},
            },
          },
        },
      });
      expect(store['one']!.context, {
        'id': 'b',
        'parent_id': 'p',
        'user_id': 'u',
      });
      expect(store['one']!.changed, 1);
      expect(store['one']!.updated, 3);
      expect(store['one']!.attributes, {'x': null});
      store.apply({
        'c': {
          'one': {
            '+': {
              'lc': 4,
              'c': {'parent_id': null},
            },
          },
        },
      });
      expect(store['one']!.context, {
        'id': 'b',
        'parent_id': null,
        'user_id': 'u',
      });
      expect(store['one']!.updated, 4);
      expect(
        () => store.apply({
          'a': {'third': base},
          'c': {'missing': {}},
        }),
        throwsFormatException,
      );
      expect(store.length, 2);
      store.apply({
        'a': {'two': base},
      }, snapshot: true);
      expect(store.ids, ['two']);
    },
  );

  test('50 and 2000 entity workloads retain every off-screen update', () {
    for (final count in [50, 2000]) {
      final replay = Replay(count)..start();
      for (int i = 0; i < 40; i++) {
        replay.advance();
      }
      expect(replay.store.length, count);
      expect(
        replay.store['sensor.sample_${count - 1}']!.updated,
        greaterThan(1700000000),
      );
    }
  });
}
