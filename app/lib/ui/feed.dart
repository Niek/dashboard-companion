import 'dart:async';
import 'dart:ui' show FramePhase;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../state/entity_store.dart';
import '../state/replay.dart';

class Feed extends StatefulWidget {
  const Feed({super.key, required this.replayCount});
  final int replayCount;
  @override
  State<Feed> createState() => _FeedState();
}

class _FeedState extends State<Feed> {
  final scroll = ScrollController();
  final rows = <String, ValueNotifier<int>>{};
  late final EntityStore store;
  late final String subtitle;
  late List<String> ids;
  Timer? timer;
  bool scrolling = false;
  int frames = 0;
  int slow = 0;
  int budget = 16667;
  final samples = <FrameTiming>[];
  Stopwatch? touch;
  Stopwatch? resumed;

  late final AppLifecycleListener lifecycle;

  AppLifecycleListener _watchResume() => AppLifecycleListener(
    onResume: () {
      final watch = resumed = Stopwatch()..start();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && watch == resumed) {
          debugPrint('Replay resumeFrameMs=${watch.elapsedMilliseconds}');
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    },
  );

  @override
  void initState() {
    super.initState();
    final replay = Replay(widget.replayCount)..start();
    store = replay.store;
    subtitle =
        '50 tiles · snapshot ${(replay.decodeMicros / 1000).toStringAsFixed(1)} ms';
    timer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => replay.advance(),
    );
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _updateList();
    store.onMembership = () => setState(_updateList);
    store.onUpdate = (id) => rows[id]?.value++;
    lifecycle = _watchResume();
  }

  void _updateList() {
    ids = store.ids.take(50).toList();
    for (final id in rows.keys.where((id) => !ids.contains(id)).toList()) {
      rows.remove(id)!.dispose();
    }
    for (final id in ids) {
      rows.putIfAbsent(id, () => ValueNotifier(0));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    final hz = view.display.refreshRate;
    if (hz > 0) budget = (1000000 / hz).round();
    debugPrint(
      'Replay entities=${widget.replayCount} $subtitle viewport=${MediaQuery.sizeOf(context).width}x${MediaQuery.sizeOf(context).height} hz=$hz',
    );
  }

  void _timings(List<FrameTiming> batch) {
    if (!scrolling) return;
    samples.addAll(batch);
  }

  Future<void> _scroll() async {
    if (scrolling) return;
    final scheduler = SchedulerBinding.instance;
    final feedback = touch;
    samples.clear();
    setState(() {
      scrolling = true;
      frames = slow = 0;
    });
    await scheduler.endOfFrame;
    if (!mounted) return;
    if (feedback != null) {
      debugPrint('Replay inputToFrameMs=${feedback.elapsedMilliseconds}');
    }
    final start = scheduler.currentSystemFrameTimeStamp.inMicroseconds;
    for (int i = 0; i < 6 && mounted; i++) {
      await scroll.animateTo(
        i.isEven ? scroll.position.maxScrollExtent : 0,
        duration: const Duration(seconds: 4),
        curve: Curves.linear,
      );
    }
    if (!mounted) return;
    final end = scheduler.currentSystemFrameTimeStamp.inMicroseconds;
    // Release builds batch FrameTiming callbacks roughly once a second.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    final build = <int>[];
    final raster = <int>[];
    for (final sample in samples) {
      final stamp = sample.timestampInMicroseconds(FramePhase.vsyncStart);
      if (stamp < start || stamp > end) continue;
      build.add(sample.buildDuration.inMicroseconds);
      raster.add(sample.rasterDuration.inMicroseconds);
      if (build.last > budget || raster.last > budget) slow++;
    }
    samples.clear();
    setState(() {
      frames = build.length;
      scrolling = false;
    });
    if (frames == 0) return;
    int p95(List<int> values) => (values..sort())[(frames * .95).ceil() - 1];
    final slots = ((end - start) / budget).round() + 1;
    debugPrint(
      'Replay entities=${store.length} frames=$frames slots=$slots '
      'overBudget=$slow budgetUs=$budget buildP95Us=${p95(build)} '
      'rasterP95Us=${p95(raster)}',
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    scroll.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_timings);
    store.onMembership = null;
    store.onUpdate = null;
    for (final row in rows.values) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Offline replay')),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${store.length} entities',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(subtitle),
                  Row(
                    children: [
                      Listener(
                        onPointerDown: (_) => touch = Stopwatch()..start(),
                        child: FilledButton.tonal(
                          onPressed: scrolling ? null : _scroll,
                          child: Text(
                            scrolling ? 'Scrolling…' : 'Run scroll test',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (frames > 0)
                        Expanded(child: Text('$slow / $frames over budget')),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(10),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  mainAxisExtent: 92,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: ids.length,
                itemBuilder: (context, index) {
                  final id = ids[index];
                  return ValueListenableBuilder<int>(
                    valueListenable: rows[id]!,
                    builder: (context, _, child) {
                      final entity = store[id];
                      if (entity == null) return const SizedBox.shrink();
                      final attrs = entity.attributes;
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '${attrs['friendly_name'] ?? id}',
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${entity.state} ${attrs['unit_of_measurement'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(color: colors.primary),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
