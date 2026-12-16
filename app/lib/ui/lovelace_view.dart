import 'dart:math';

import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models/entity.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/card_normalizer.dart';
import '../lovelace/visibility.dart';
import '../state/registry_store.dart';
import 'dashboard_density.dart';
import 'dashboard_image.dart';
import 'entity_card.dart';
import 'markdown_card.dart';

const _inset = 8.0;

// Keep each group of three player buttons together on narrow screens.
const _playerWidth = 164.0;
bool _hasPlayer(NormalizedCard card) =>
    card.kind == 'media-control' ||
    card.kind == 'tile' &&
        objects(
          card.source['features'],
        ).any((feature) => label(feature['type']).startsWith('media-player-'));

typedef _Item = Widget Function();

class LovelaceView extends StatefulWidget {
  const LovelaceView({
    super.key,
    required this.view,
    required this.actions,
    required this.revision,
    required this.cached,
  });
  final Json view;
  final ActionRunner actions;
  final Listenable revision;
  final bool cached;

  @override
  State<LovelaceView> createState() => _LovelaceViewState();
}

class _LovelaceViewState extends State<LovelaceView>
    with WidgetsBindingObserver {
  DashboardImageCache? _images;

  @override
  void didHaveMemoryPressure() => _images?.clear();

  final stops = <VoidCallback>[];
  final generators = <NormalizedCard>[];
  // Stable keyed builders let the sliver move unaffected rows without rebuilding
  // them. Only mounted rows create cards, subscriptions and decoded pictures.
  final _rows = <int, List<Widget>>{};
  double? _columnWidth;
  RegistryStore? registry;
  late List<NormalizedCard> main;
  late List<List<NormalizedCard>> sections;
  late List<CardSpec> badges;
  NormalizedCard? header;
  late VisibilityRules rules;
  Json get view => widget.view;
  DashboardDensity get _density => DashboardDensity.of(context);
  double get _gap => _density.columnGap;
  bool get _compact => _density == DashboardDensity.compact;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _normalize();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows.clear();
  }

  @override
  void didUpdateWidget(LovelaceView old) {
    super.didUpdateWidget(old);
    // Parent updates include registry replacement, permissions and refresh.
    _rows.clear();
    if (view != old.view ||
        widget.actions != old.actions ||
        widget.cached != old.cached) {
      _normalize(previous: old);
    }
  }

  void _normalize({LovelaceView? previous}) {
    final client = widget.actions.client;
    _images?.dispose();
    _images = null;
    // Only carry rendered data across a refresh on the same live connection.
    final prior = {
      if (previous != null &&
          previous.actions.client == client &&
          !previous.cached)
        for (final node in generators) node.path: node.auto!,
    };
    for (final stop in stops) {
      stop();
    }
    stops.clear();
    generators.clear();
    final normalizer = CardNormalizer();
    final normalized = normalizer.normalizeView(view, 'view');
    main = normalized.main;
    sections = normalized.sections;
    header = normalized.header;
    badges = normalized.badges;
    final owners = <NormalizedCard, int>{};
    void assign(NormalizedCard node, int section) {
      owners[node] = section;
      for (final child in node.children) {
        assign(child, section);
      }
    }

    for (final (i, group) in sections.indexed) {
      for (final node in group) {
        assign(node, i);
      }
    }
    final affected = <String, Set<int>>{};
    for (final node in normalizer.entries) {
      final section = owners[node];
      for (final id in dependencies(node.spec.options['visibility'])) {
        final targets = affected[id] ??= {};
        if (section != null) targets.add(section);
      }
      final auto = node.auto;
      if (auto == null) continue;
      void invalidate() {
        setState(() {
          node.invalidate();
          _rows.remove(section);
        });
      }

      generators.add(node);
      stops.add(node.invalidate);
      final template = auto.template;
      if (template != null && !client.closed && !widget.cached) {
        final last = prior[node.path];
        if (last != null) auto.retainRender(last);
        stops.add(
          client.watchTemplateResult(template, (result) {
            if (!mounted) return;
            auto.updateTemplate(result);
            invalidate();
          }, config: node.source),
        );
      }
      stops.add(
        client.store.watchChanges((id, before, after) {
          if (!node.needsGeneration &&
              auto.affected(id, before, after, client.registry)) {
            invalidate();
          }
        }),
      );
    }
    // Only structural conditions trigger a layout pass. Entity values have
    // individual listeners owned by the lazily mounted tiles and badges.
    for (final badge in badges) {
      // An absent badge has no mounted row to notice it becoming available.
      if (badge.id.isNotEmpty) {
        var present = client.store[badge.id] != null;
        stops.add(
          client.store.watch(badge.id, () {
            final next = client.store[badge.id] != null;
            if (mounted && next != present) setState(() => present = next);
          }),
        );
      }
      for (final id in dependencies(badge.options['visibility'])) {
        affected[id] ??= {};
      }
    }
    for (final MapEntry(key: id, value: targets) in affected.entries) {
      var state = client.store[id]?.state;
      stops.add(
        client.store.watch(id, () {
          final next = client.store[id]?.state;
          if (!mounted || next == state) return;
          state = next;
          setState(() => targets.forEach(_rows.remove));
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _images?.dispose();
    for (final stop in stops) {
      stop();
    }
    super.dispose();
  }

  Widget _entity(CardSpec spec, {double? tileWidth}) => EntityCard(
    key: ValueKey(spec.id),
    spec: spec,
    tileWidth: tileWidth,
    imageCache: _images,
    actions: widget.actions,
    revision: widget.revision,
  );

  Widget _leaf(NormalizedCard card, double width) {
    final theme = Theme.of(context);
    if (widget.cached) {
      return Container(
        height: card.original == 'heading'
            ? (_compact ? 22 : 40)
            : _density.tileHeight,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
      );
    }
    if (card.kind == 'placeholder' || card.auto != null) {
      return Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            'Unavailable · ${card.original}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    if (card.kind == 'markdown') {
      return MarkdownCard(
        header: card == header,
        // Like URL actions, opening a link does not write to Home Assistant.
        readOnly: card.spec.inheritedReadOnly,
        client: widget.actions.client,
        content: card.source['content'] as String,
        title: label(card.source['title']),
      );
    }
    return _entity(card.spec, tileWidth: width);
  }

  NormalizedCard? _generate(NormalizedCard node) {
    final client = widget.actions.client;
    final auto = node.auto!;
    if (!auto.available(client.registry)) return node;
    if (auto.waiting && !client.closed && !widget.cached) return null;
    if (!auto.ready) return node;
    final child = auto.resolve(client.store, client.registry);
    if (child == null) return null;
    if (child == node.source['else']) return node.children.single;
    // Keep generated children out of the source inventory. Invalidate old
    // specs immediately, including any that outlive the row in a detail sheet.
    late final NormalizedCard result;
    result = CardNormalizer().normalize(
      child,
      '${node.path}.card',
      guards: [
        ...node.spec.options['visibility'],
        () => node.generated == result && registry == client.registry,
      ],
      readOnly: node.spec.inheritedReadOnly,
      depth: node.depth + 1,
    );
    return result;
  }

  bool _visible(NormalizedCard node) {
    if (!node.spec.visible(rules)) return false;
    if (node.auto == null) return true;
    if (node.needsGeneration) {
      node.generated = _generate(node);
      node.needsGeneration = false;
    }
    return node.generated != null;
  }

  // Flatten vertical content, even inside grids, before handing the item
  // factories to a sliver. No offscreen child owns a state subscription.
  List<_Item> _expand(NormalizedCard node, double width) {
    if (!_visible(node)) return [];
    switch (node.kind) {
      case 'custom:auto-entities':
        final child = node.generated!;
        return child == node
            ? [() => _leaf(node, width)]
            : _expand(child, width);
      case 'vertical-stack' || 'conditional':
        return [for (final child in node.children) ..._expand(child, width)];
      case 'horizontal-stack' || 'grid':
        final requested = node.kind == 'grid'
            ? node.source['columns'] ?? 3
            : node.children.length;
        final children = node.children.where(_visible).toList();
        final minWidth = children.any(_hasPlayer) ? _playerWidth + _gap : 104;
        final count = min(
          requested is int && requested > 0 ? requested : 1,
          max(1, width ~/ minWidth),
        );
        return [
          for (var i = 0; i < children.length; i += count)
            ..._row(
              children.skip(i).take(count).toList(),
              width,
              columns: node.kind == 'grid' ? count : null,
              square: node.kind == 'grid' && node.source['square'] != false,
            ),
        ];
      case 'picture-glance':
        return [
          () => _leaf(node, width),
          for (final row in node.rows) () => _entity(row),
        ];
      case 'entities':
        final title = node.source['title'];
        return [
          if (title is String)
            () => Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          for (final row in node.rows) () => _entity(row),
        ];
      default:
        return [() => _leaf(node, width)];
    }
  }

  List<_Item> _row(
    List<NormalizedCard> cards,
    double width, {
    int? columns,
    bool square = false,
  }) {
    final count = columns ?? cards.length;
    final cellWidth = (width - _gap * (count - 1)) / count;
    final cells = [for (final c in cards) _expand(c, cellWidth)];
    final length = cells.fold<int>(0, (n, list) => max(n, list.length));
    _Item line(int index) =>
        () => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < count; i++) ...[
              if (i > 0) SizedBox(width: _gap),
              Expanded(
                child: i < cells.length && index < cells[i].length
                    ? ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: square ? cellWidth : 0,
                        ),
                        child: cells[i][index](),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        );
    return List.generate(length, line);
  }

  List<Widget> _section(List<NormalizedCard> cards, double width) {
    final items = <Widget>[];
    final half = <NormalizedCard>[];
    final padding = EdgeInsets.only(bottom: _density.rowGap);
    // Position within the source card stays stable when an earlier card
    // appears or disappears, including for paired rows and multi-row stacks.
    void add(NormalizedCard card, List<_Item> rows) {
      for (final (i, item) in rows.indexed) {
        items.add(
          Builder(
            key: ValueKey((card.path, i)),
            builder: (_) => Padding(padding: padding, child: item()),
          ),
        );
      }
    }

    void flush() {
      if (half.isNotEmpty) add(half.first, _row(half, width, columns: 2));
      half.clear();
    }

    for (final card in cards) {
      if (!_visible(card)) continue;
      final options = card.source['grid_options'];
      final cols = options is Json ? options['columns'] : null;
      final simpleTile =
          card.original == 'tile' &&
          card.source['vertical'] != true &&
          objects(card.source['features']).isEmpty;
      final autoPair =
          cols == null &&
          simpleTile &&
          width >= 294 &&
          MediaQuery.textScalerOf(context).scale(14) <= 16;
      final pairWidth = _hasPlayer(card) ? 2 * _playerWidth + _gap : 240;
      if (autoPair ||
          (width >= pairWidth && cols is int && cols > 0 && cols <= 6)) {
        half.add(card);
        if (half.length == 2) flush();
      } else {
        flush();
        add(card, _expand(card, width));
      }
    }
    flush();
    return items;
  }

  Widget _list(List<_Item> items) => SliverList.builder(
    itemCount: items.length,
    itemBuilder: (_, i) => Padding(
      padding: EdgeInsets.only(bottom: _density.rowGap),
      child: items[i](),
    ),
  );

  Iterable<Widget> _header(double viewport) sync* {
    if (header == null && badges.isEmpty) return;
    final config = view['header'];
    final options = config is Json ? config : const <String, dynamic>{};
    final layout = options['layout'] ?? 'center';
    final centered = layout == 'center';
    final top = options['badges_position'] == 'top';
    final width = viewport - 2 * _inset;
    final client = widget.actions.client;
    final visible = badges
        .where(
          (badge) =>
              badge.visible(rules) &&
              (badge.id.isEmpty ||
                  client.store[badge.id] != null &&
                      client.registry.visible(badge.id)),
        )
        .toList();
    final responsive =
        layout == 'responsive' && viewport >= 768 && visible.isNotEmpty;
    final headingWidth = min(700.0, responsive ? (width - _gap) / 2 : width);
    final items = header == null ? <_Item>[] : _expand(header!, headingWidth);
    final sideBySide = responsive && items.isNotEmpty;

    Widget badgeBar() {
      final children = [
        for (final badge in visible)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: viewport * .75),
            child: _entity(badge),
          ),
      ];
      // Wide responsive headers always wrap badges against the trailing edge.
      if (!sideBySide && options['badges_wrap'] == 'scroll') {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: Row(
              mainAxisAlignment: centered
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              spacing: _gap,
              children: children,
            ),
          ),
        );
      }
      return Wrap(
        alignment: sideBySide
            ? WrapAlignment.end
            : centered
            ? WrapAlignment.center
            : WrapAlignment.start,
        spacing: _gap,
        runSpacing: _gap,
        children: children,
      );
    }

    if (sideBySide) {
      // Keep multi-row stacks lazy, just like cards in the view body.
      yield SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: _inset),
        sliver: items.length > 1
            ? _columns([
                _list(items),
                _list([badgeBar]),
              ])
            : _list([
                () => Row(
                  crossAxisAlignment: top
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.end,
                  spacing: _gap,
                  children: [
                    SizedBox(width: headingWidth, child: items.single()),
                    Expanded(child: badgeBar()),
                  ],
                ),
              ]),
      );
      return;
    }

    Widget badgeSliver() => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: _inset,
          vertical: _compact ? 2 : 6,
        ),
        child: badgeBar(),
      ),
    );
    if (top && visible.isNotEmpty) yield badgeSliver();
    if (items.isNotEmpty) {
      final extra = width - headingWidth;
      final start = centered ? extra / 2 : 0.0;
      yield SliverPadding(
        padding: EdgeInsetsDirectional.only(
          start: _inset + start,
          end: _inset + extra - start,
        ),
        sliver: DefaultTextStyle.merge(
          textAlign: centered ? TextAlign.center : TextAlign.start,
          child: _list(items),
        ),
      );
    }
    if (!top && visible.isNotEmpty) yield badgeSliver();
  }

  Widget _columns(List<Widget> columns, {bool sidebar = false}) {
    if (columns.length == 1) return columns.first;
    return SliverCrossAxisGroup(
      slivers: [
        for (final (i, sliver) in columns.indexed)
          SliverCrossAxisExpanded(
            flex: sidebar && i == 0 ? 2 : 1,
            sliver: SliverPadding(
              padding: EdgeInsets.only(
                left: i == 0 ? 0 : _gap / 2,
                right: i == columns.length - 1 ? 0 : _gap / 2,
              ),
              sliver: sliver,
            ),
          ),
      ],
    );
  }

  Widget _layout(double viewport) {
    final type = view['type'] ?? (view['panel'] == true ? 'panel' : 'masonry');
    final width = viewport - 2 * _inset;
    final limit = view['max_columns'];
    final maxColumns = limit is int && limit > 0 ? limit : 4;
    if (type == 'sections') {
      // Keep HA's column breakpoints, but let a single section use the
      // space up to the same width limit as the dashboard header.
      final gap = viewport <= 600 ? 8 : 32;
      final fit = (viewport - gap) ~/ (320 + gap);
      final count = max(1, min(fit, min(maxColumns, sections.length)));
      final gaps = _gap * (count - 1);
      final bodyWidth = min(width, count == 1 ? 700.0 : 500.0 * count + gaps);
      final columnWidth = (bodyWidth - gaps) / count;
      if (_columnWidth != columnWidth) {
        _rows.clear();
        _columnWidth = columnWidth;
      }
      final columns = List.generate(count, (_) => <Widget>[]);
      for (final (i, group) in sections.indexed) {
        columns[i % count].addAll(_rows[i] ??= _section(group, columnWidth));
      }
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: (width - bodyWidth) / 2),
        sliver: _columns([
          for (final rows in columns) SliverList.list(children: rows),
        ]),
      );
    }
    if (type == 'sidebar') {
      bool side(NormalizedCard n) =>
          n.source['view_layout'] is Json &&
          n.source['view_layout']['position'] == 'sidebar';
      final wide = width >= 680;
      final primary = [
        for (final n in main.where((n) => !side(n)))
          ..._expand(n, wide ? width * .66 : width),
      ];
      final aside = [
        for (final n in main.where(side))
          ..._expand(n, wide ? width * .33 : width),
      ];
      return wide
          ? _columns([_list(primary), _list(aside)], sidebar: true)
          : _list([...primary, ...aside]);
    }
    if (type == 'panel') {
      if (main.isEmpty) return _list([]);
      final items = _expand(main.first, width);
      if (items.length != 1) return _list(items);
      return SliverFillRemaining(hasScrollBody: false, child: items.single());
    }
    if (type != 'masonry') {
      return const SliverToBoxAdapter(child: Text('Unsupported view layout.'));
    }
    // HA Masonry adds a column every 300 px, up to four.
    final n = min(maxColumns, (viewport ~/ 300).clamp(1, 4));
    final items = [
      for (final card in main) ..._expand(card, (width - _gap * (n - 1)) / n),
    ];
    if (n == 1) return _list(items);
    return SliverMasonryGrid.count(
      crossAxisCount: n,
      mainAxisSpacing: _density.rowGap,
      crossAxisSpacing: _gap,
      childCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.actions.client;
    if (registry != client.registry || client.closed) {
      _images?.dispose();
      _images = null;
    }
    if (!client.closed) _images ??= DashboardImageCache(client);
    if (registry != client.registry) {
      for (final node in generators) {
        node.invalidate();
      }
      registry = client.registry;
    }
    rules = VisibilityRules(
      client.store,
      client.userId,
      MediaQuery.sizeOf(context).width,
    );
    return LayoutBuilder(
      builder: (_, box) => CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (!_compact && (header != null || badges.isNotEmpty))
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
          ..._header(box.maxWidth),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_inset, 2, _inset, 8),
            sliver: _layout(box.maxWidth),
          ),
        ],
      ),
    );
  }
}
