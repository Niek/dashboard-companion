// Offline release benchmark. Run only in a temporary macOS host (docs/development.md).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/lovelace/auto_dashboard.dart';
import 'package:dashboard_companion/state/registry_store.dart';
import 'package:dashboard_companion/state/replay.dart';
import 'package:dashboard_companion/ui/dashboard_image.dart';
import 'package:dashboard_companion/ui/home.dart';
import 'package:material_ui/material_ui.dart';

class _Offline extends HaClient {
  late Uint8List png;

  @override
  Future<Uint8List> loadImage(String source) async => png;
}

final _binding = WidgetsFlutterBinding.ensureInitialized();
final _key = GlobalKey();

Iterable<T> _descendants<T>(Element root) sync* {
  final children = <Element>[];
  root.visitChildren(children.add);
  for (final child in children) {
    if (child.widget is T) yield child.widget as T;
    if (child is StatefulElement && child.state is T) yield child.state as T;
    yield* _descendants<T>(child);
  }
}

String _stats(List<int> values) {
  values.sort();
  return '${values[(values.length - 1) ~/ 2]}/${values[(values.length * .95).ceil() - 1]}';
}

Future<void> _frames(String name, void Function(int) update) async {
  final batch = <ui.FrameTiming>[];
  void collect(List<ui.FrameTiming> frames) => batch.addAll(frames);
  _binding.addTimingsCallback(collect);
  int now() => _binding.currentSystemFrameTimeStamp.inMicroseconds;
  for (var i = 0; i < 20; i++) {
    update(i);
    await _binding.endOfFrame;
  }
  final start = now();
  for (var i = 0; i < 120; i++) {
    update(i);
    await _binding.endOfFrame;
  }
  final end = now();
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  _binding.removeTimingsCallback(collect);
  batch.removeWhere((frame) {
    final t = frame.timestampInMicroseconds(ui.FramePhase.vsyncStart);
    return t <= start || t > end;
  });
  stdout.writeln(
    '$name frames=${batch.length} '
    'buildUs=${_stats([for (final f in batch) f.buildDuration.inMicroseconds])} '
    'rasterUs=${_stats([for (final f in batch) f.rasterDuration.inMicroseconds])}',
  );
}

Future<void> main() async {
  if (!Platform.isMacOS) throw UnsupportedError('Use the macOS benchmark host');
  final client = _Offline()..store = (Replay(2000)..start()).store;
  client.registry = RegistryStore.from({
    'config/area_registry/list': [
      for (var i = 0; i < 25; i++) {'area_id': 'r$i', 'name': 'Room $i'},
    ],
    'config/entity_registry/list_for_display': {
      'entities': [
        for (final (i, id) in client.store.ids.indexed)
          {'ei': id, 'ai': 'r${i % 25}'},
      ],
    },
  });
  final times = <int>[];
  for (var i = 0; i < 110; i++) {
    final watch = Stopwatch()..start();
    final groups = sections(client.store, client.registry);
    watch.stop();
    if (groups.length != 25 || groups.first.ids.length != 80) exit(2);
    if (i >= 10) times.add(watch.elapsedMicroseconds);
  }
  stdout.writeln('groupUs=${_stats(times)}');
  client.store.apply({
    'a': {
      for (final id in ['input_boolean.show', 'light.desk'])
        id: {'s': 'off', 'lc': 1, 'c': 'id'},
    },
  });
  final dashboard = Dashboard('lovelace', 'lovelace', {
    'views': [
      {
        'type': 'sections',
        'sections': [
          for (var i = 0; i < 25; i++)
            {
              'cards': [
                if (i == 0)
                  {
                    'type': 'heading',
                    'heading': 'Visible',
                    'visibility': [
                      {'entity': 'input_boolean.show', 'state': 'on'},
                    ],
                  },
                if (i == 1)
                  {
                    'type': 'custom:auto-entities',
                    'show_empty': false,
                    'filter': {
                      'include': [
                        {'domain': 'light', 'state': 'on'},
                      ],
                    },
                  },
                for (var j = 0; j < 6; j++)
                  {'type': 'tile', 'entity': 'sensor.sample_${6 * i + j}'},
              ],
            },
        ],
      },
    ],
  });
  final home = Dashboard('home', 'home', null);
  final page = ValueNotifier(dashboard);
  runApp(
    MaterialApp(
      home: ValueListenableBuilder(
        valueListenable: page,
        builder: (_, value, _) => HomePage(
          key: _key,
          client: client,
          dashboard: value,
          readOnly: true,
          logout: () {},
          reload: (_) async {},
        ),
      ),
    ),
  );
  await _binding.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final view = View.of(_key.currentContext!);
  final viewport = view.physicalSize / view.devicePixelRatio;
  stdout.writeln(
    'viewport=${viewport.width}x${viewport.height} dpr=${view.devicePixelRatio}',
  );
  for (final id in ['input_boolean.show', 'light.desk']) {
    await _frames(
      id,
      (i) => client.store.apply({
        'c': {
          id: {
            '+': {'s': i.isEven ? 'on' : 'off'},
          },
        },
      }),
    );
  }
  final scroll = _descendants<ScrollableState>(_key.currentContext! as Element)
      .firstWhere((s) => s.position.axis == Axis.vertical)
      .position;
  await _frames('scroll', (i) => scroll.jumpTo((i < 60 ? i : 120 - i) * 8.0));
  await _frames('switch', (i) => page.value = i.isEven ? home : dashboard);

  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xff5793b6), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1920, 1080);
  client.png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
  image.dispose();
  picture.dispose();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Wrap(
          children: [
            for (var i = 0; i < 7; i++)
              SizedBox(
                width: 220,
                child: DashboardImage(client: client, source: '/local/$i.png'),
              ),
          ],
        ),
      ),
    ),
  );
  await _binding.endOfFrame;
  for (var i = 0; i < 100; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final images = _descendants<RawImage>(_binding.rootElement!)
        .map((w) => w.image)
        .whereType<ui.Image>()
        .toList();
    if (images.length == 7) {
      final bytes = images.fold<int>(
        0,
        (sum, img) => sum + img.width * img.height * 4,
      );
      stdout.writeln(
        'pictures=7 pixelBytes=$bytes sourceBytesEach=${client.png.length}',
      );
      exit(0);
    }
  }
  exit(3);
}
