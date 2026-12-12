import 'dart:convert';

import '../core/models/entity.dart';
import 'entity_store.dart';

/// Reproducible wire-format workload. Always display the first 50 tiles.
class Replay {
  Replay(this.count);
  final int count;
  final store = EntityStore();
  int tick = 0;
  int decodeMicros = 0;

  String _id(int i) => 'sensor.sample_$i';

  void start() {
    final frame = jsonEncode({
      'a': {
        for (var i = 0; i < count; i++)
          _id(i): {
            's': (18 + i % 80 / 10).toStringAsFixed(1),
            'a': {
              'friendly_name': 'Temperature ${i + 1}',
              'unit_of_measurement': '°C',
              'device_class': 'temperature',
              'state_class': 'measurement',
              'supported_features': 0,
            },
            'c': 'context-$i',
            'lc': 1700000000,
          },
      },
    });
    final watch = Stopwatch()..start();
    store.apply(jsonDecode(frame) as Json, snapshot: true);
    decodeMicros = watch.elapsedMicroseconds;
  }

  void advance() {
    tick++;
    // Four visible changes at 4 Hz and a burst of 50 off-screen changes.
    final first = (tick * 4) % 50;
    final ids = [
      for (int i = 0; i < 4; i++) (first + i) % 50,
      if (count > 50)
        for (int i = 0; i < 50; i++) 50 + (tick * 50 + i) % (count - 50),
    ];
    final frame = jsonEncode({
      'c': {
        for (final i in ids)
          _id(i): {
            '+': {
              's': (18 + (tick + i) % 80 / 10).toStringAsFixed(1),
              'lc': 1700000000 + tick / 4,
              'c': 'update-$tick',
            },
          },
      },
    });
    store.apply(jsonDecode(frame) as Json);
  }
}
