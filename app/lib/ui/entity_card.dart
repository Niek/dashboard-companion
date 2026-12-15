import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models/entity.dart';
import '../core/timing.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/card_color.dart';
import '../lovelace/entity_presenter.dart';
import '../lovelace/visibility.dart';

import '../lovelace/card_normalizer.dart';
import 'cover_tile.dart';
import 'dashboard_density.dart';
import 'dashboard_image.dart';
import 'icons/mdi.dart';
import 'media_player.dart';
import 'tile_features.dart';
import 'more_info.dart';
import 'weather_card.dart';

class EntityCard extends StatefulWidget {
  const EntityCard({
    super.key,
    required this.spec,
    required this.actions,
    required this.revision,
    this.tileWidth,
    this.imageCache,
    this.sheet = false,
  });
  final CardSpec spec;
  final ActionRunner actions;
  final Listenable revision;
  final double? tileWidth;
  final DashboardImageCache? imageCache;
  final bool sheet;
  @override
  State<EntityCard> createState() => _EntityCardState();
}

class _EntityCardState extends State<EntityCard> {
  final stops = <VoidCallback>[];
  CardSpec get card => widget.spec;
  ActionRunner get runner => widget.actions;
  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() {
    final store = runner.client.store;
    stops.add(runner.feedback.watch(card.feedbackId, _changed));
    for (final id in {
      if (card.id.isNotEmpty) card.id,
      if (card.options['camera_image'] is String)
        card.options['camera_image'] as String,
      ...dependencies(card.options['visibility']),
    }) {
      stops.add(store.watch(id, _changed));
    }
    if (widget.sheet) widget.revision.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _stop(EntityCard old) {
    for (final stop in stops) {
      stop();
    }
    stops.clear();
    if (old.sheet) old.revision.removeListener(_changed);
  }

  @override
  void didUpdateWidget(EntityCard old) {
    super.didUpdateWidget(old);
    if (old.spec != card ||
        old.actions != runner ||
        old.revision != widget.revision) {
      _stop(old);
      _watch();
    }
  }

  @override
  void dispose() {
    _stop(widget);
    super.dispose();
  }

  Future<bool> _confirm(String text) async {
    final original = card;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Confirm action'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return mounted && accepted == true && original == card && runner.active;
  }

  void _failure() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Action failed or could not be confirmed. Check the current state.',
        ),
      ),
    );
  }

  Future<void> _send(String service, Json data, {bool confirm = false}) async {
    if (runner.client.refreshing || runner.client.registryPending) return;
    if (runner.feedback.blocked(card.id, service, data)) return;
    if (confirm && !await _confirm('${pretty(service)} ${card.id}?')) return;
    if (!mounted) return;
    try {
      if (DashboardTiming.enabled) {
        final watch = Stopwatch()..start();
        DashboardTiming.mark('actionStart');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) DashboardTiming.mark('actionFrame', watch);
        });
      }
      await runner.run(
        card,
        MediaQuery.sizeOf(context).width,
        service,
        data: data,
        confirmed: confirm,
      );
    } catch (_) {
      _failure();
    }
  }

  void _show(CardSpec target) {
    final current = widget;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .82,
        child: EntityCard(
          spec: target,
          actions: current.actions,
          revision: current.revision,
          sheet: true,
        ),
      ),
    );
  }

  Future<void> _dispatch(Json action) async {
    if (action['action'] == 'toggle' &&
        runner.feedback.blocked(card.id, 'toggle')) {
      return;
    }
    final confirmation = action['confirmation'];
    final url = action['action'] == 'url';
    final confirm = url || confirmation == true || confirmation is Json;
    if (confirm) {
      final prompt = confirmation is Json
          ? label(confirmation['text'], 'Run this action?')
          : 'Run this action?';
      if (!await _confirm(url ? '$prompt\n${action['url_path']}' : prompt)) {
        return;
      }
    }
    if (!mounted || !runner.active) return;
    final client = runner.client;
    final width = MediaQuery.sizeOf(context).width;
    if (!card.visible(VisibilityRules(client.store, client.userId, width)) ||
        client.switching ||
        client.needsReload) {
      return;
    }
    try {
      switch (action['action']) {
        case 'toggle':
          await _send('toggle', {});
        case 'perform-action' || 'call-service':
          await runner.perform(card, width, action, confirmed: confirm);
        case 'navigate':
          if (!client.closed) runner.navigate?.call(action['navigation_path']);
        case 'url':
          if (!client.closed &&
              !await launchUrl(
                Uri.parse(action['url_path']),
                mode: LaunchMode.externalApplication,
              )) {
            _failure();
          }
        case 'more-info':
          final id = label(action['entity'], card.id);
          if (id.isNotEmpty) {
            _show(
              id == card.id
                  ? card
                  : CardSpec(
                      id,
                      inheritedReadOnly: card.readOnly,
                      options: {'visibility': card.options['visibility']},
                    ),
            );
          }
      }
    } catch (_) {
      _failure();
    }
  }

  Widget _target(Widget child, {bool icon = false, BorderRadius? radius}) {
    final client = runner.client;
    VoidCallback? gesture(String field) {
      final key = icon ? 'icon_$field' : field;
      final action = card.action(key);
      if (action == null) return null;
      final kind = action['action'];
      if (kind == 'toggle' &&
          (!runner.canAct(card, MediaQuery.sizeOf(context).width) ||
              !allowedService(card.id, client.store[card.id]!, 'toggle', {}))) {
        return card.options.containsKey(key) ? null : () => _show(card);
      }
      if (kind != 'more-info' &&
          (client.closed || client.needsReload || client.switching)) {
        return null;
      }
      if (['perform-action', 'call-service'].contains(kind) &&
          (!client.canWrite || runner.readOnly)) {
        return null;
      }
      return () => _dispatch(action);
    }

    return InkWell(
      borderRadius: radius,
      onTap: gesture('tap_action'),
      onDoubleTap: gesture('double_tap_action'),
      onLongPress: gesture('hold_action'),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = _content(context);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        if (runner.active && runner.feedback.visible(card.feedbackId))
          Positioned(
            top: 2,
            right: 3,
            child: IgnorePointer(
              child: Icon(
                Icons.hourglass_top,
                size: 14,
                color: Theme.of(context).colorScheme.primary,
                semanticLabel: 'Waiting for Home Assistant',
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(BuildContext context) {
    final client = runner.client;
    final width = MediaQuery.sizeOf(context).width;
    final entity = client.store[card.id];
    final opts = card.options;
    final type = opts['type'] ?? 'tile';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (!card.visible(VisibilityRules(client.store, client.userId, width)) ||
        (card.id.isNotEmpty &&
            (entity == null || !client.registry.visible(card.id))) ||
        (widget.sheet && (!runner.active || client.needsReload))) {
      return widget.sheet
          ? const Center(child: Text('Entity unavailable.'))
          : const SizedBox.shrink();
    }
    final p = entity == null
        ? null
        : EntityPresenter(
            card.id,
            runner.feedback.display(card.id, entity),
            client.registry,
            options: opts,
          );
    final showControls = client.refreshing || client.registryPending
        ? client.supportsControls && !runner.readOnly && !card.readOnly
        : runner.canAct(card, width);
    if (widget.sheet && p != null) {
      return MoreInfo(
        client: client,
        presenter: p,
        canWrite: showControls,
        send: _send,
      );
    }
    final configured = cardColor(
      opts['color'],
      dark: colors.brightness == Brightness.dark,
    );
    final accent = configured == null
        ? null
        : p == null || p.colorActive
        ? Color(configured)
        : colors.onSurfaceVariant;
    final color = accent ?? p?.color(colors) ?? colors.primary;
    final density = DashboardDensity.of(context);
    final compact = density == DashboardDensity.compact;
    final row = type == 'entities';
    final heading = type == 'heading';
    final badge = type == 'badge';
    final iconToggles =
        showControls &&
        entity != null &&
        card.tap(icon: true) == Tap.toggle &&
        allowedService(card.id, entity, 'toggle', {});
    final title = label(
      opts['heading'],
      p?.name ??
          label(opts['name'], label(opts['label'], label(opts['title']))),
    );
    final featureSpecs = type == 'tile' && showControls
        ? objects(opts['features'])
        : const <Json>[];
    final singleControl = featureSpecs.length == 1 && opts['vertical'] != true
        ? featureSpecs.single['type']
        : null;
    final canInline =
        singleControl == 'toggle' ||
        singleControl == 'light-brightness' &&
            opts['features_position'] != 'bottom';
    // Reserve room for the larger icon and label before switching sizes.
    final narrow =
        (widget.tileWidth ?? double.infinity) <
        (canInline && !compact ? 240 : 200);
    final iconExtent = !compact && !narrow && type == 'tile' ? 56.0 : 48.0;
    final narrowControl = narrow && canInline;
    final name = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style:
          (heading ? theme.textTheme.titleMedium : theme.textTheme.titleSmall)
              ?.copyWith(
                fontSize: switch (type) {
                  'heading' when !compact => 18,
                  'tile' when !compact && !narrow => 16,
                  'tile' when narrowControl => 13,
                  _ => null,
                },
                letterSpacing: narrowControl ? -0.2 : null,
                fontWeight: FontWeight.w600,
              ),
    );
    final value = Text(
      (type == 'tile' ? p?.tileValue : p?.value) ?? '',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: type == 'entity'
          ? theme.textTheme.titleLarge
          : theme.textTheme.bodyMedium?.copyWith(
              fontSize: !compact && type == 'tile' ? 13 : null,
              color: colors.onSurfaceVariant,
            ),
    );
    final glyph =
        p?.icon ??
        mdi[label(opts['icon']).replaceFirst('mdi:', '')] ??
        Icons.dashboard_outlined;
    final iconSize = switch (type) {
      'badge' => compact ? 16.0 : 18.0,
      'heading' when !compact => 22.0,
      'tile' when !compact && !narrow => 24.0,
      _ => 20.0,
    };
    final icon = Icon(glyph, color: color, size: iconSize);
    // Keep the configured glyph colour even when it nearly matches the card.
    late final needsBacking =
        accent != null &&
        (colors.brightness == Brightness.dark
            ? accent.computeLuminance() < .08
            : accent.computeLuminance() > .62);
    late final backing = BoxDecoration(
      shape: BoxShape.circle,
      color: needsBacking ? colors.onSurface.tint(.6) : color.tint(.12),
    );
    late final plainIcon = needsBacking
        ? DecoratedBox(decoration: backing, child: icon)
        : icon;
    late final symbol = DecoratedBox(
      decoration: backing,
      child: Padding(padding: const EdgeInsets.all(6), child: icon),
    );
    if (heading) {
      return _target(
        Padding(
          padding: compact
              ? const EdgeInsets.fromLTRB(4, 5, 4, 1)
              : const EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: Row(
            children: [
              if (opts['icon'] != null) ...[
                plainIcon,
                const SizedBox(width: 8),
              ],
              Expanded(child: name),
            ],
          ),
        ),
      );
    }
    final showValue =
        p != null &&
        opts['hide_state'] != true &&
        opts['show_state'] != false &&
        (!['button', 'shortcut'].contains(type) || opts['show_state'] == true);
    final showName =
        opts['show_name'] != false && (!badge || opts['show_name'] == true);
    final showIcon = opts['show_icon'] != false;
    final info = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [if (showName) name, if (showValue) value],
    );
    final caption = showName && title.isNotEmpty;
    Widget summary() => Row(
      children: [
        if (caption) Expanded(flex: 3, child: name),
        if (showValue)
          Flexible(
            flex: 2,
            child: Align(alignment: Alignment.centerRight, child: value),
          ),
      ],
    );
    // Text and icon tiles fit inside the rounded surface. Bound only their
    // ink effects, leaving edge-to-edge images and complex controls clipped.
    final simple =
        (type == 'tile' || row) &&
        featureSpecs.isEmpty &&
        !iconToggles &&
        p?.domain != 'cover' &&
        opts['vertical'] != true;
    final radius = BorderRadius.circular(
      row
          ? 10
          : badge
          ? 32
          : 13,
    );
    Widget content;
    if (type == 'weather-forecast' && p != null) {
      content = _target(WeatherCard(client: client, presenter: p));
    } else if (type == 'tile' &&
        p?.domain == 'cover' &&
        objects(opts['features']).any((f) => f['type'] == 'cover-position')) {
      content = CoverTile(
        key: ValueKey((card.id, runner)),
        presenter: p!,
        accent: accent,
        send: showControls ? _send : null,
        target: _target,
      );
    } else if (type == 'media-control' && p != null) {
      content = MediaPlayer(
        tileWidth: widget.tileWidth,
        imageCache: widget.imageCache,
        presenter: p,
        client: client,
        send: showControls ? _send : null,
        header: _target(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: summary(),
          ),
        ),
      );
    } else if (type == 'picture' ||
        type == 'picture-entity' ||
        type == 'picture-glance') {
      final camera = label(opts['camera_image']);
      final cameraState = client.store[camera];
      if (camera.isNotEmpty &&
          (cameraState == null || !client.registry.visible(camera))) {
        return const SizedBox.shrink();
      }
      final target = cameraState == null
          ? p
          : EntityPresenter(camera, cameraState, client.registry);
      final states = opts['state_image'];
      final source = label(
        states is Json ? states[p?.state] : null,
        label(opts['image'], target == null ? '' : entityImage(target)),
      );
      content = _target(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (source.isNotEmpty)
              DashboardImage(
                cache: widget.imageCache,
                client: client,
                source: source,
                revision: target?.domain == 'image' ? target?.state : null,
                tapToZoom: !opts.containsKey('tap_action'),
                snapshot: target?.domain == 'camera',
                fit: switch (opts['fit_mode']) {
                  'cover' => BoxFit.cover,
                  'fill' => BoxFit.fill,
                  _ => BoxFit.contain,
                },
              )
            else if (!caption && !showValue)
              const Center(child: Text('Image unavailable')),
            if (caption || showValue)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: summary(),
              ),
          ],
        ),
      );
    } else if (badge || type == 'shortcut' || type == 'button') {
      final vertical = type == 'button' && opts['vertical'] != false;
      content = _target(
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? (badge ? 5 : 10) : (badge ? 8 : 14),
          ),
          child: vertical
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (showIcon) symbol,
                    if (showName) name,
                    if (showValue) value,
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (showIcon) plainIcon,
                    if (showIcon && (showName || showValue))
                      const SizedBox(width: 6),
                    Flexible(child: info),
                  ],
                ),
        ),
      );
    } else {
      final vertical = !row && opts['vertical'] == true;
      final iconTarget = Tooltip(
        message: iconToggles ? 'Toggle $title' : title,
        child: _target(
          SizedBox(
            width: iconExtent,
            height: 48,
            child: Center(child: symbol),
          ),
          icon: true,
          radius: simple ? radius : null,
        ),
      );
      final body = _target(
        Container(
          constraints: BoxConstraints(
            minHeight: row || vertical ? 48 : density.tileHeight,
          ),
          alignment: vertical ? Alignment.center : Alignment.centerLeft,
          padding: narrow
              ? const EdgeInsets.only(right: 2)
              : const EdgeInsets.only(right: 6, left: 2),
          child: row
              ? Row(
                  children: [
                    Expanded(child: name),
                    if (!iconToggles) Flexible(child: value),
                  ],
                )
              : info,
        ),
        radius: simple ? radius : null,
      );
      final features = [
        if (p != null)
          for (final (i, f) in featureSpecs.indexed)
            TileFeature(
              key: ValueKey((card.id, i, f['type'], runner)),
              type: label(f['type']),
              options: f,
              controls: f.containsKey('controls')
                  ? (f['controls'] is List ? f['controls'] as List : const [])
                  : null,
              presenter: p,
              accent: accent,
              send: _send,
            ),
      ];
      // Keep adjacent switches and dimmers on the same row at every width.
      late final controlWidth =
          (widget.tileWidth ?? 0) -
          (showIcon ? iconExtent : 0) -
          (narrow ? 4.5 : 6) * MediaQuery.textScalerOf(context).scale(14);
      Widget? inlineFeature;
      if (canInline && features.isNotEmpty && controlWidth >= 56) {
        final feature = features.single;
        if (feature.type == 'toggle') {
          inlineFeature = Padding(
            padding: EdgeInsetsDirectional.only(
              end: narrow
                  ? 4
                  : compact
                  ? 8
                  : 12,
            ),
            child: feature,
          );
        } else {
          // Use a shorter track in phone grids, retaining the 48 dp hit area.
          inlineFeature = ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: narrow
                  ? (controlWidth - 10).clamp(64.0, 88.0)
                  : (controlWidth - (compact ? 8 : 24)).clamp(88.0, 220.0),
              maxHeight: 48,
            ),
            child: SliderTheme(
              data: SliderTheme.of(
                context,
              ).copyWith(padding: const EdgeInsets.symmetric(horizontal: 12)),
              child: feature,
            ),
          );
        }
      }
      content = vertical
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [if (showIcon) iconTarget, body],
            )
          : Row(
              children: [
                if (showIcon) iconTarget,
                Expanded(child: body),
                ?inlineFeature,
                if (row && iconToggles)
                  Switch(
                    value: p!.active,
                    activeTrackColor: accent,
                    activeThumbColor: accent?.contrastingInk,
                    onChanged: (_) =>
                        _dispatch(card.action('icon_tap_action')!),
                  ),
              ],
            );
      if (features.isNotEmpty && inlineFeature == null) {
        content = Column(
          mainAxisSize: MainAxisSize.min,
          children: [content, ...features],
        );
      }
    }
    return Material(
      color: compact ? colors.surfaceContainerLow : colors.surfaceContainer,
      clipBehavior: simple ? Clip.none : Clip.antiAlias,
      borderRadius: radius,
      child: content,
    );
  }
}
