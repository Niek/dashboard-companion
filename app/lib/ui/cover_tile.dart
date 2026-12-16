import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../lovelace/action_runner.dart';
import '../lovelace/entity_presenter.dart';
import 'tile_features.dart';

const _height = 80.0;
const _rail = 12.0;
const _travel = _height - _rail;

class CoverTile extends StatefulWidget {
  const CoverTile({
    super.key,
    required this.presenter,
    required this.accent,
    required this.send,
    required this.target,
  });
  final EntityPresenter presenter;
  final Color? accent;
  final Send? send;
  final Widget Function(Widget, {bool icon}) target;

  @override
  State<CoverTile> createState() => _CoverTileState();
}

class _CoverTileState extends State<CoverTile> {
  int? drag;
  EntityPresenter get p => widget.presenter;

  int? get position {
    final raw = p.attrs['current_position'];
    if (p.state == 'unavailable' ||
        p.state == 'unknown' ||
        raw is! num ||
        !raw.isFinite ||
        raw < 0 ||
        raw > 100) {
      return null;
    }
    return raw.round();
  }

  bool allows(String service) =>
      widget.send != null &&
      p.state != 'unknown' &&
      allowedService(
        p.id,
        p.entity,
        service,
        service == 'set_cover_position' ? {'position': 50} : {},
      );

  @override
  void didUpdateWidget(CoverTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (position == null || !allows('set_cover_position')) drag = null;
  }

  void submit(int value) {
    if (value != position && position != null && allows('set_cover_position')) {
      widget.send!('set_cover_position', {'position': value});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final accent = widget.accent;
    final value = drag ?? position;
    final moving =
        drag == null && (p.state == 'opening' || p.state == 'closing');
    final status = switch (value) {
      null => p.value,
      _ when moving => '${pretty(p.state)} · $value%',
      100 => 'Fully open',
      0 => 'Closed',
      _ => '$value% open',
    };
    final buttons = <Widget>[];
    void button(
      String service,
      IconData icon, {
      bool disabled = false,
      bool highlight = false,
    }) {
      if (!allows(service)) return;
      buttons.add(
        Expanded(
          child: IconButton(
            tooltip: pretty(service),
            onPressed: disabled || p.blocked(service)
                ? null
                : () => widget.send!(service, {}),
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
              backgroundColor: highlight ? accent ?? c.primary : null,
              foregroundColor: highlight
                  ? accent?.contrastingInk ?? c.onPrimary
                  : c.onSurface,
            ),
            icon: Icon(icon, size: service == 'stop_cover' ? 20 : 23),
          ),
        ),
      );
    }

    button(
      'open_cover',
      Icons.keyboard_arrow_up,
      disabled: !moving && value == 100,
    );
    button('stop_cover', Icons.stop, highlight: moving);
    button(
      'close_cover',
      Icons.keyboard_arrow_down,
      disabled: !moving && value == 0,
    );
    final info = widget.target(
      Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (p.options['show_name'] != false)
              Text(
                p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            if (p.options['hide_state'] != true &&
                p.options['show_state'] != false)
              Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 13,
                  color: moving && accent == null
                      ? c.primary
                      : c.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
    final controls = Container(
      height: 36,
      decoration: BoxDecoration(
        color: c.surfaceContainerHighest.withValues(alpha: .65),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(children: buttons),
    );
    return Padding(
      padding: const EdgeInsets.all(6),
      child: LayoutBuilder(
        builder: (_, box) {
          final narrow = box.maxWidth < 156;
          final width = narrow ? 36.0 : (box.maxWidth - 115).clamp(42.0, 66.0);
          Widget blind = value == null
              ? Center(child: Icon(p.icon, color: accent ?? p.color(c)))
              : _Blind(open: value, accent: accent);
          if (value != null &&
              allows('set_cover_position') &&
              !p.blocked('set_cover_position')) {
            void change(DragUpdateDetails details) {
              final target =
                  (100 * (1 - (details.localPosition.dy - _rail / 2) / _travel))
                      .round()
                      .clamp(0, 100);
              if (target != drag) setState(() => drag = target);
            }

            blind = Semantics(
              label: '${p.name} position',
              value: '$value% open',
              increasedValue: '${(value + 5).clamp(0, 100)}% open',
              decreasedValue: '${(value - 5).clamp(0, 100)}% open',
              onIncrease: value < 100
                  ? () => submit((value + 5).clamp(0, 100))
                  : null,
              onDecrease: value > 0
                  ? () => submit((value - 5).clamp(0, 100))
                  : null,
              child: Listener(
                // A cancelled pointer can also end a recognised vertical drag.
                onPointerCancel: (_) => setState(() => drag = null),
                child: GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: change,
                  onVerticalDragCancel: () => setState(() => drag = null),
                  onVerticalDragEnd: (_) {
                    final target = drag;
                    setState(() => drag = null);
                    if (target != null) submit(target);
                  },
                  child: blind,
                ),
              ),
            );
          }
          final row = Row(
            children: [
              if (value != null || p.options['show_icon'] != false) ...[
                SizedBox(
                  width: width,
                  height: _height,
                  child: widget.target(blind, icon: true),
                ),
                const SizedBox(width: 7),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    info,
                    if (!narrow && buttons.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      controls,
                    ],
                  ],
                ),
              ),
            ],
          );
          if (narrow && buttons.isNotEmpty) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [row, const SizedBox(height: 4), controls],
            );
          }
          return row;
        },
      ),
    );
  }
}

class _Blind extends StatelessWidget {
  const _Blind({required this.open, required this.accent});
  final int open;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final edge = _travel * (1 - open / 100);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color:
                accent?.tint(.16) ??
                (dark ? const Color(0xff293c3c) : const Color(0xffd5e7e5)),
          ),
          Center(child: Container(width: 2, color: c.surfaceContainerLow)),
          Center(child: Container(height: 2, color: c.surfaceContainerLow)),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: edge + 1,
            child: ColoredBox(
              color:
                  accent?.tint(.68) ??
                  (dark ? const Color(0xff3d7974) : const Color(0xff54a39b)),
            ),
          ),
          for (double y = 7; y < edge - 1; y += 7)
            Positioned(
              top: y,
              left: 0,
              right: 0,
              height: 1,
              child: ColoredBox(
                color: c.surfaceContainerLow.withValues(alpha: .32),
              ),
            ),
          Positioned(
            top: edge,
            left: 0,
            right: 0,
            height: _rail,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: accent ?? c.primary,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(5),
                ),
              ),
              child: Center(
                child: Container(
                  width: 19,
                  height: 3,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    color: accent?.contrastingInk ?? c.onPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
