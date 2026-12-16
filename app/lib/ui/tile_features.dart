import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../lovelace/action_runner.dart';
import '../lovelace/climate.dart';
import '../lovelace/entity_presenter.dart';
import '../core/models/entity.dart';

typedef Send = Future<void> Function(String service, Json data, {bool confirm});

extension ControlColor on Color {
  Color tint(double opacity) => withValues(alpha: a * opacity);

  // Choose whichever of black and white gives the higher contrast ratio.
  Color get contrastingInk =>
      computeLuminance() > .179 ? Colors.black : Colors.white;
}

class TileFeature extends StatelessWidget {
  const TileFeature({
    super.key,
    required this.type,
    required this.presenter,
    required this.send,
    this.accent,
    this.controls,
    this.options = const {},
  });
  final String type;
  final EntityPresenter presenter;
  final Send send;
  final Color? accent;
  final List? controls;
  final Json options;

  IconData _modeIcon(String mode) => switch (mode) {
    'off' => Icons.power_settings_new,
    'heat' => Icons.local_fire_department,
    'cool' => Icons.ac_unit,
    'dry' => Icons.water_drop_outlined,
    'fan_only' => Icons.air,
    'heat_cool' => Icons.thermostat,
    _ => Icons.auto_mode,
  };

  Widget _modeSelector(BuildContext context) {
    final p = presenter;
    final supported = hvacModes(p.entity);
    final requested = options['hvac_modes'];
    final modes = !options.containsKey('hvac_modes')
        ? supported
        : requested is List
        ? requested
              .whereType<String>()
              .where(supported.contains)
              .toSet()
              .toList()
        : const <String>[];
    if (modes.isEmpty) return const SizedBox.shrink();
    void select(String? mode) {
      if (mode != null && mode != p.state) {
        send('set_hvac_mode', {'hvac_mode': mode});
      }
    }

    if (options['style'] == 'dropdown') {
      return Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: DropdownButton<String>(
          isExpanded: true,
          underline: const SizedBox.shrink(),
          value: modes.contains(p.state) ? p.state : null,
          hint: const Text('Mode'),
          items: [
            for (final mode in modes)
              DropdownMenuItem(
                value: mode,
                child: Row(
                  children: [
                    Icon(_modeIcon(mode), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pretty(mode),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: p.blocked('set_hvac_mode') ? null : select,
        ),
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        for (final mode in modes)
          IconButton.filledTonal(
            isSelected: mode == p.state,
            tooltip: pretty(mode),
            onPressed: p.blocked('set_hvac_mode') ? null : () => select(mode),
            icon: Icon(_modeIcon(mode)),
          ),
      ],
    );
  }

  Widget _targetControl(BuildContext context) {
    final p = presenter;
    final target = ClimateTarget.from(p.domain, p.entity);
    if (target == null) return const SizedBox.shrink();
    Future<void> submit(num value) =>
        send(target.service, {target.field: target.rounded(value)});
    final label = Text(
      p.formatTarget(target.current),
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (options['style'] == 'slider') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          label,
          LiveSlider(
            activeColor: accent,
            min: target.min.toDouble(),
            max: target.max.toDouble(),
            current: target.current.toDouble(),
            step: target.step.toDouble(),
            submit: submit,
          ),
        ],
      );
    }
    Widget adjust(bool up) {
      final next = target.rounded(
        target.current + (up ? target.step : -target.step),
      );
      return IconButton.filledTonal(
        tooltip: '${up ? "Increase" : "Decrease"} target ${target.field}',
        onPressed: target.accepts(next) ? () => submit(next) : null,
        icon: Icon(up ? Icons.add : Icons.remove),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: LayoutBuilder(
        builder: (_, box) {
          final down = adjust(false), up = adjust(true);
          if (box.maxWidth < 150) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                label,
                Wrap(children: [down, up]),
              ],
            );
          }
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              down,
              Flexible(
                child: SizedBox(
                  width: 82,
                  child: Center(
                    child: FittedBox(fit: BoxFit.scaleDown, child: label),
                  ),
                ),
              ),
              up,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = presenter;
    bool allows(String service, [Map<String, dynamic> data = const {}]) =>
        allowedService(p.id, p.entity, service, data);
    if (type == 'climate-hvac-modes' && p.domain == 'climate') {
      return _modeSelector(context);
    }
    if (type == 'target-temperature' && p.domain == 'climate' ||
        type == 'target-humidity' && p.domain == 'humidifier') {
      return _targetControl(context);
    }
    if (p.domain == 'media_player' && type.startsWith('media-player-')) {
      final muted = p.attrs['is_volume_muted'];
      final level = p.attrs['volume_level'];
      final knownLevel =
          level is num && level.isFinite && level >= 0 && level <= 1;
      final slider =
          knownLevel && allows('volume_set', {'volume_level': level});
      final mute =
          muted is bool && allows('volume_mute', {'is_volume_muted': !muted})
          ? IconButton(
              tooltip: muted ? 'Unmute' : 'Mute',
              onPressed: p.blocked('volume_mute')
                  ? null
                  : () => send('volume_mute', {'is_volume_muted': !muted}),
              icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
            )
          : null;
      Widget button(
        String service,
        String tooltip,
        IconData icon, {
        bool main = false,
      }) {
        final VoidCallback? press = p.blocked(service)
            ? null
            : () => send(service, {});
        return main
            ? IconButton.filled(
                tooltip: tooltip,
                onPressed: press,
                icon: Icon(icon),
              )
            : IconButton(tooltip: tooltip, onPressed: press, icon: Icon(icon));
      }

      if (type == 'media-player-playback') {
        bool show(String service) =>
            allows(service) &&
            (controls == null ||
                controls!.contains(service) ||
                (service == 'media_play' || service == 'media_pause') &&
                    controls!.contains('media_play_pause'));
        return Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (show('media_previous_track'))
              button(
                'media_previous_track',
                'Previous track',
                Icons.skip_previous,
              ),
            if (show('media_play'))
              button('media_play', 'Play', Icons.play_arrow, main: true),
            if (show('media_pause'))
              button('media_pause', 'Pause', Icons.pause, main: true),
            if (show('media_stop') &&
                (controls != null ||
                    !show('media_pause') && !show('media_play')))
              button('media_stop', 'Stop', Icons.stop),
            if (show('media_next_track'))
              button('media_next_track', 'Next track', Icons.skip_next),
            if (controls != null) ...[
              if (show('volume_down'))
                button('volume_down', 'Volume down', Icons.remove),
              if (controls!.contains('volume_mute')) ?mute,
              if (show('volume_up'))
                button('volume_up', 'Volume up', Icons.add),
            ],
          ],
        );
      }
      if (type == 'media-player-volume-slider' && slider) {
        return Row(
          children: [
            ?mute,
            Expanded(
              child: Semantics(
                label: 'Volume',
                child: LiveSlider(
                  activeColor: accent,
                  min: 0,
                  max: 100,
                  current: level * 100.0,
                  submit: (value) =>
                      send('volume_set', {'volume_level': value / 100}),
                ),
              ),
            ),
          ],
        );
      }
      if (type == 'media-player-volume-buttons' ||
          type == 'media-player-volume-slider') {
        final step = allows('volume_up');
        if (!step && !slider && mute == null) return const SizedBox.shrink();
        Widget adjust(bool up) {
          final service = up ? 'volume_up' : 'volume_down';
          final tooltip = up ? 'Volume up' : 'Volume down';
          final icon = up ? Icons.add : Icons.remove;
          if (step) return button(service, tooltip, icon);
          // Some players only accept absolute levels.
          final target = ((level * 100).round() + (up ? 5 : -5)).clamp(0, 100);
          return IconButton(
            tooltip: tooltip,
            icon: Icon(icon),
            onPressed: target / 100 == level
                ? null
                : () => send('volume_set', {'volume_level': target / 100}),
          );
        }

        return Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (step || slider) adjust(false),
            if (mute != null)
              mute
            else if (knownLevel)
              Text(
                '${(level * 100).round()}%',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            if (step || slider) adjust(true),
          ],
        );
      }
    }
    if ((type == 'toggle' ||
            type == 'humidifier-toggle' && p.domain == 'humidifier') &&
        allows('toggle')) {
      return Switch(
        value: p.active,
        activeTrackColor: accent,
        activeThumbColor: accent?.contrastingInk,
        onChanged: p.blocked('toggle') ? null : (_) => send('toggle', {}),
      );
    }
    if (type == 'cover-open-close' && p.domain == 'cover') {
      return Wrap(
        children: [
          for (final name in ['open_cover', 'stop_cover', 'close_cover'])
            if (allows(name))
              IconButton(
                tooltip: pretty(name),
                onPressed: p.blocked(name) ? null : () => send(name, {}),
                icon: Icon(switch (name) {
                  'open_cover' => Icons.keyboard_arrow_up,
                  'close_cover' => Icons.keyboard_arrow_down,
                  _ => Icons.stop,
                }),
              ),
        ],
      );
    }
    if (type == 'light-brightness') {
      final current = p.attrs['brightness'];
      if (current is num &&
          current.isFinite &&
          allows('turn_on', {'brightness': 50})) {
        return Semantics(
          label: 'Brightness',
          child: LiveSlider(
            enabled: !p.blocked('turn_on', {'brightness': current}),
            activeColor: accent,
            min: 1,
            max: 255,
            current: current.toDouble(),
            submit: (value) => send('turn_on', {'brightness': value.round()}),
          ),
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
    this.activeColor,
    this.step = 1,
    this.enabled = true,
  });
  final double min, max, current, step;
  final bool enabled;
  final Color? activeColor;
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
    activeColor: widget.activeColor,
    min: widget.min,
    max: widget.max,
    value: (drag ?? widget.current).clamp(widget.min, widget.max),
    label: (drag ?? widget.current).toStringAsFixed(1),
    onChanged: widget.enabled ? change : null,
    onChangeEnd: widget.enabled ? (v) => change(v, end: true) : null,
  );
}
