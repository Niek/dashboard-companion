import 'dart:math';

import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models/entity.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/card_normalizer.dart';
import '../lovelace/visibility.dart';
import 'entity_card.dart';
import 'markdown_card.dart';

const _gap = 6.0;
const _inset = 8.0;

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

class _LovelaceViewState extends State<LovelaceView> {
  final stops = <VoidCallback>[];
  late List<NormalizedCard> main;
  late List<List<NormalizedCard>> sections;
  late List<CardSpec> badges;
  NormalizedCard? header;
  late VisibilityRules rules;
  Json get view => widget.view;

  @override
  void initState() {
    super.initState();
    _normalize();
  }

  @override
  void didUpdateWidget(LovelaceView old) {
    super.didUpdateWidget(old);
    if (view != old.view || widget.actions != old.actions) _normalize();
  }

  void _normalize() {
    for (final stop in stops) {
      stop();
    }
    stops.clear();
    final normalizer = CardNormalizer();
    final normalized = normalizer.normalizeView(view, 'view');
    main = normalized.main;
    sections = normalized.sections;
    header = normalized.header;
    badges = normalized.badges;
    // Only structural conditions trigger a layout pass. Entity values have
    // individual listeners owned by the lazily mounted tiles and badges.
    final ids = {
      for (final entry in normalizer.entries)
        ...dependencies(entry.spec.options['visibility']),
    };
    for (final id in ids) {
      stops.add(
        widget.actions.client.store.watch(id, () {
          if (mounted) setState(() {});
        }),
      );
    }
  }

  @override
  void dispose() {
    for (final stop in stops) {
      stop();
    }
    super.dispose();
  }

  Widget _entity(CardSpec spec) => EntityCard(
    spec: spec,
    actions: widget.actions,
    revision: widget.revision,
  );

  Widget _leaf(NormalizedCard card) {
    final theme = Theme.of(context);
    if (widget.cached) {
      return Container(
        height: card.original == 'heading' ? 22 : 52,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
      );
    }
    if (card.kind == 'placeholder') {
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
        client: widget.actions.client,
        content: card.source['content'] as String,
        title: label(card.source['title']),
      );
    }
    return _entity(card.spec);
  }

  // Flatten vertical content, even inside grids, before handing the item
  // factories to a sliver. No offscreen child owns a state subscription.
  List<_Item> _expand(NormalizedCard node, double width) {
    if (!node.spec.visible(rules)) return [];
    switch (node.kind) {
      case 'vertical-stack' || 'conditional':
        return [for (final child in node.children) ..._expand(child, width)];
      case 'horizontal-stack' || 'grid':
        final requested = node.kind == 'grid'
            ? node.source['columns'] ?? 3
            : node.children.length;
        final count = min(
          requested is int && requested > 0 ? requested : 1,
          max(1, width ~/ 104),
        );
        final children = node.children
            .where((n) => n.spec.visible(rules))
            .toList();
        return [
          for (var i = 0; i < children.length; i += count)
            ..._row(
              children.skip(i).take(count).toList(),
              width,
              columns: node.kind == 'grid' ? count : null,
              square: node.kind == 'grid' && node.source['square'] != false,
            ),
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
        return [() => _leaf(node)];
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
              if (i > 0) const SizedBox(width: _gap),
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

  List<_Item> _section(List<NormalizedCard> cards, double width) {
    final items = <_Item>[];
    final half = <NormalizedCard>[];
    void flush() {
      if (half.isNotEmpty) items.addAll(_row(half, width, columns: 2));
      half.clear();
    }

    for (final card in cards) {
      if (!card.spec.visible(rules)) continue;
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
      if (autoPair || (width >= 240 && cols is int && cols > 0 && cols <= 6)) {
        half.add(card);
        if (half.length == 2) flush();
      } else {
        flush();
        items.addAll(_expand(card, width));
      }
    }
    flush();
    return items;
  }

  Widget _list(List<_Item> items) => SliverList.builder(
    itemCount: items.length,
    itemBuilder: (_, i) =>
        Padding(padding: const EdgeInsets.only(bottom: 4), child: items[i]()),
  );

  Widget _columns(List<List<_Item>> columns, {bool sidebar = false}) {
    if (columns.length == 1) return _list(columns.first);
    return SliverCrossAxisGroup(
      slivers: [
        for (final (i, items) in columns.indexed)
          SliverCrossAxisExpanded(
            flex: sidebar && i == 0 ? 2 : 1,
            sliver: SliverPadding(
              padding: EdgeInsets.only(
                left: i == 0 ? 0 : _gap / 2,
                right: i == columns.length - 1 ? 0 : _gap / 2,
              ),
              sliver: _list(items),
            ),
          ),
      ],
    );
  }

  Widget _layout(double width) {
    final type = view['type'] ?? (view['panel'] == true ? 'panel' : 'masonry');
    final limit = view['max_columns'];
    final count = min(
      limit is int && limit > 0 ? limit : 4,
      width < 520 - 2 * _inset
          ? 1
          : width <= 900 - 2 * _inset
          ? 2
          : width < 1250
          ? 3
          : 4,
    );
    if (type == 'sections') {
      final columns = List.generate(count, (_) => <_Item>[]);
      for (final (i, group) in sections.indexed) {
        columns[i % count].addAll(
          _section(group, (width - _gap * (count - 1)) / count),
        );
      }
      return _columns(columns);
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
          ? _columns([primary, aside], sidebar: true)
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
    final n = min(3, count);
    final items = [
      for (final card in main) ..._expand(card, (width - _gap * (n - 1)) / n),
    ];
    if (n == 1) return _list(items);
    return SliverMasonryGrid.count(
      crossAxisCount: n,
      mainAxisSpacing: 4,
      crossAxisSpacing: _gap,
      childCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.actions.client;
    rules = VisibilityRules(
      client.store,
      client.userId,
      MediaQuery.sizeOf(context).width,
    );
    return LayoutBuilder(
      builder: (_, box) => CustomScrollView(
        slivers: [
          if (header != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: _inset),
              sliver: _list(_expand(header!, box.maxWidth - _inset * 2)),
            ),
          if (badges.isNotEmpty)
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: _inset,
                  vertical: 2,
                ),
                child: Row(
                  spacing: 6,
                  children: [
                    for (final badge in badges)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: box.maxWidth * .75,
                        ),
                        child: _entity(badge),
                      ),
                  ],
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(_inset, 2, _inset, 8),
            sliver: _layout(box.maxWidth - _inset * 2),
          ),
        ],
      ),
    );
  }
}
