import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../lovelace/action_runner.dart';
import '../lovelace/entity_presenter.dart';
import '../core/models/entity.dart';

typedef Send = Future<void> Function(String service, Json data, {bool confirm});

class TileFeature extends StatelessWidget {
  const TileFeature({
    super.key,
    required this.type,
    required this.presenter,
    required this.send,
  });
  final String type;
  final EntityPresenter presenter;
  final Send send;

  @override
  Widget build(BuildContext context) {
    final p = presenter;
    bool allows(String service, [Map<String, dynamic> data = const {}]) =>
        allowedService(p.id, p.entity, service, data);
    if (type == 'toggle' && allows('toggle')) {
      return Switch(value: p.active, onChanged: (_) => send('toggle', {}));
    }
    if (type == 'cover-open-close' && p.domain == 'cover') {
      return Wrap(
        children: [
          for (final name in ['open_cover', 'stop_cover', 'close_cover'])
            if (allows(name))
              IconButton(
                tooltip: pretty(name),
                onPressed: () => send(name, {}),
                icon: Icon(switch (name) {
                  'open_cover' => Icons.keyboard_arrow_up,
                  'close_cover' => Icons.keyboard_arrow_down,
                  _ => Icons.stop,
                }),
              ),
        ],
      );
    }
    final cover = type == 'cover-position';
    if (cover || type == 'light-brightness') {
      final current = p.attrs[cover ? 'current_position' : 'brightness'];
      final service = cover ? 'set_cover_position' : 'turn_on';
      final field = cover ? 'position' : 'brightness';
      if (current is num && current.isFinite && allows(service, {field: 50})) {
        return LiveSlider(
          min: cover ? 0 : 1,
          max: cover ? 100 : 255,
          current: current.toDouble(),
          submit: (value) => send(service, {field: value.round()}),
        );
      }
    }
    return const SizedBox.shrink();
  }
}

/// One in-flight write, one latest value. A release bypasses the cooldown
/// but waits for any earlier command to finish.
class LiveSlider extends StatefulWidget {
  const LiveSlider({
    super.key,
    required this.min,
    required this.max,
    required this.current,
    required this.submit,
    this.step = 1,
  });
  final double min, max, current, step;
  final Future<void> Function(double) submit;
  @override
  State<LiveSlider> createState() => _LiveSliderState();
}

class _LiveSliderState extends State<LiveSlider> {
  Timer? cooldown;
  double? drag, pending;
  bool sending = false, released = false;

  void change(double v, {bool end = false}) {
    final value =
        (widget.min + ((v - widget.min) / widget.step).round() * widget.step)
            .clamp(widget.min, widget.max);
    setState(() {
      drag = pending = value;
      released = end;
    });
    if (end) cooldown?.cancel();
    _flush();
  }

  Future<void> _flush() async {
    if (!mounted || sending || pending == null || cooldown?.isActive == true) {
      return;
    }
    final value = pending!;
    pending = null;
    sending = true;
    if (!released) cooldown = Timer(const Duration(milliseconds: 200), _flush);
    try {
      await widget.submit(value);
    } finally {
      sending = false;
      if (mounted) {
        if (pending != null) {
          _flush();
        } else if (released) {
          setState(() => drag = null);
        }
      }
    }
  }

  @override
  void dispose() {
    cooldown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Slider(
    min: widget.min,
    max: widget.max,
    value: (drag ?? widget.current).clamp(widget.min, widget.max),
    label: (drag ?? widget.current).toStringAsFixed(1),
    onChanged: change,
    onChangeEnd: (v) => change(v, end: true),
  );
}
