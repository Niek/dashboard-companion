import '../core/models/entity.dart';
import 'action_runner.dart';
import 'auto_entities.dart';
import 'card_color.dart';

enum Support { supported, adapted, simplified, unsupported }

const supportedFeatures = {
  'toggle',
  'cover-position',
  'cover-open-close',
  'light-brightness',
  'media-player-playback',
  'media-player-volume-slider',
  'media-player-volume-buttons',
};

List<dynamic> conditions(Json node, [List<dynamic> parent = const []]) => [
  ...parent,
  if (node.containsKey('visibility'))
    ...(node['visibility'] is List ? node['visibility'] as List : [null]),
];

List<Json> objects(dynamic items) =>
    items is List ? items.whereType<Json>().toList() : [];
String label(dynamic value, [String fallback = '']) =>
    value is String ? value : fallback;

/// One entry per source card. Row and badge specs never inflate source counts.
class NormalizedCard {
  NormalizedCard(
    this.path,
    this.depth,
    this.source,
    this.spec,
    this.kind,
    this.support,
    this.omissions, {
    this.auto,
  });
  final int depth;
  final String path, kind;
  final Json source;
  final CardSpec spec;
  final Support support;
  final List<String> omissions;
  final List<NormalizedCard> children = [];
  final List<CardSpec> rows = [];
  final AutoEntities? auto;
  NormalizedCard? generated;
  bool needsGeneration = true;
  void invalidate() {
    generated = null;
    needsGeneration = true;
  }

  String get original => label(source['type'], 'unknown');
}

typedef NormalizedView = ({
  NormalizedCard? header,
  List<NormalizedCard> main,
  List<List<NormalizedCard>> sections,
  List<CardSpec> badges,
});

class CardNormalizer {
  final entries = <NormalizedCard>[];
  static const _known = {
    'horizontal-stack',
    'vertical-stack',
    'grid',
    'conditional',
    'heading',
    'tile',
    'button',
    'shortcut',
    'entity',
    'entities',
    'markdown',
    'picture',
    'picture-entity',
    'picture-glance',
    'media-control',
    'weather-forecast',
  };

  List<NormalizedCard> cards(
    dynamic items,
    String path, {
    List<dynamic> guards = const [],
    bool readOnly = false,
    int depth = 1,
  }) {
    return [
      for (final (i, item) in objects(items).indexed)
        normalize(
          item,
          '$path[$i]',
          guards: guards,
          readOnly: readOnly,
          depth: depth,
        ),
    ];
  }

  NormalizedCard normalize(
    Json source,
    String path, {
    List<dynamic> guards = const [],
    bool readOnly = false,
    int depth = 1,
  }) {
    final original = label(source['type'], 'unknown');
    final id = label(source['entity']);
    final rules = conditions(source, guards);
    final auto =
        original == 'custom:auto-entities' &&
            !(readOnly && dynamicValue(source['filter']))
        ? AutoEntities.parse(source)
        : null;
    final mini = original == 'custom:mini-media-player';
    final known = mini || _known.contains(original) || auto != null;
    final locked = readOnly || !known || source['read_only'] == true;
    final issues = <String>[];
    var kind = mini ? 'media-control' : original;
    if (mini) issues.add('Uses standard media controls');
    if (kind == 'picture-glance') {
      issues.add('Entities shown as read-only rows');
    }
    if (source['camera_view'] == 'live') issues.add('Still image only');
    if (!known) {
      kind = switch (original) {
        'custom:auto-entities' => 'placeholder',
        _
            when source.containsKey('conditions') ||
                source.containsKey('filter') =>
          'placeholder',
        _ when source['cards'] is List => 'vertical-stack',
        _ when source['entities'] is List => 'entities',
        _ when id.isNotEmpty => 'tile',
        _ => 'placeholder',
      };
      issues.add('Unsupported type, controls disabled');
    }
    final content = source['content'];
    if (['tile', 'entity', 'picture-entity'].contains(kind) && id.isEmpty ||
        kind == 'media-control' &&
            !RegExp(r'^media_player\.[a-z0-9_]+$').hasMatch(id) ||
        kind == 'weather-forecast' &&
            (!RegExp(r'^weather\.[a-z0-9_]+$').hasMatch(id) ||
                source['show_forecast'] != false &&
                    !const [
                      'daily',
                      'hourly',
                      'twice_daily',
                    ].contains(source['forecast_type'] ?? 'daily')) ||
        kind == 'picture' && label(source['image']).isEmpty ||
        kind == 'markdown' &&
            (content is! String ||
                content.contains('[[[') ||
                (readOnly && dynamicValue(content))) ||
        kind == 'heading' && source['heading'] is! String ||
        kind == 'conditional' &&
            (source['conditions'] is! List || source['card'] is! Json)) {
      kind = 'placeholder';
      issues.add('Missing fields or dynamic content');
    }
    if (kind == 'markdown') {
      issues.add('Text only, no interactive links or embedded media');
    }
    if (readOnly) issues.add('Read-only parent');
    for (final field in source.keys.where(gestures.contains)) {
      if (!validAction(source[field]) ||
          ![
            'tile',
            'shortcut',
            'button',
            'entity',
            'heading',
            'picture',
            'picture-entity',
            'media-control',
            'weather-forecast',
          ].contains(kind) ||
          (field.startsWith('icon_') && kind != 'tile')) {
        issues.add(field);
      }
    }
    if (kind == 'entities' && source['entities'] is! List) {
      kind = 'placeholder';
      issues.add('Missing entity list');
    }
    for (final feature in objects(source['features'])) {
      if (kind != 'tile' || !supportedFeatures.contains(feature['type'])) {
        issues.add('Unsupported feature');
      }
    }
    for (final key in [
      'card_mod',
      'state_content',
      'show_header_toggle',
      'header',
      'footer',
      'badges',
      'theme',
    ]) {
      if (source.containsKey(key)) issues.add(key);
    }
    if (source.containsKey('color') &&
        (!const [
              'tile',
              'button',
              'entity',
              'heading',
              'shortcut',
            ].contains(kind) ||
            cardColor(source['color']) == null)) {
      issues.add('color');
    }
    final rows = <CardSpec>[];
    if ((kind == 'entities' || kind == 'picture-glance') &&
        source['entities'] is List) {
      for (final item in source['entities']) {
        final row = item is String ? <String, dynamic>{'entity': item} : item;
        if (row is! Json || row['entity'] is! String) {
          issues.add('Unsupported row');
          continue;
        }
        final unknown =
            row.containsKey('type') && row['type'] != 'simple-entity';
        if (row.containsKey('color') && cardColor(row['color']) == null) {
          issues.add('color');
        }
        if (unknown ||
            row.keys
                .where(gestures.contains)
                .any((key) => !validAction(row[key]))) {
          issues.add('Unsupported row behavior');
        }
        rows.add(
          CardSpec(
            row['entity'],
            inheritedReadOnly:
                locked || kind == 'picture-glance' || row.containsKey('type'),
            options: {
              ...row,
              'type': 'entities',
              'visibility': conditions(row, rules),
            },
          ),
        );
      }
    }
    final spec = CardSpec(
      id,
      inheritedReadOnly: locked,
      options: {...source, 'type': kind, 'visibility': rules},
    );
    final result = NormalizedCard(
      path,
      depth,
      source,
      spec,
      kind,
      kind == 'placeholder'
          ? Support.unsupported
          : issues.isNotEmpty
          ? Support.simplified
          : kind == 'shortcut' || auto != null
          ? Support.adapted
          : Support.supported,
      issues,
      auto: auto,
    );
    entries.add(result);
    result.rows.addAll(rows);
    final nested = [
      ...rules,
      if (original == 'conditional')
        {'condition': 'and', 'conditions': source['conditions']},
    ];
    final children = cards(
      source['cards'],
      '$path.cards',
      guards: nested,
      depth: depth + 1,
      readOnly: locked,
    );
    if (['grid', 'horizontal-stack', 'vertical-stack'].contains(kind)) {
      result.children.addAll(children);
    }
    for (final field in ['card', 'else', 'header', 'footer']) {
      final child = source[field];
      if (child is! Json || !child.containsKey('type')) continue;
      final template = auto != null && field == 'card';
      final fallback = auto != null && field == 'else';
      final render = kind == 'conditional' && field == 'card' || fallback;
      late final NormalizedCard node;
      node = normalize(
        template ? {...child, auto.parameter: const []} : child,
        '$path.$field',
        guards: fallback ? [...nested, () => result.generated == node] : nested,
        depth: depth + 1,
        readOnly: locked || !render && !template,
      );
      if (render) result.children.add(node);
    }
    return result;
  }

  void dashboard(Json config) {
    for (final (i, view) in objects(config['views']).indexed) {
      normalizeView(view, 'views[$i]');
    }
  }

  NormalizedView normalizeView(Json view, String path) {
    final guards = conditions(view);
    final top = view['header'];
    final header = top is Json && top['card'] is Json
        ? normalize(
            top['card'],
            '$path.header.card',
            guards: conditions(top, guards),
          )
        : null;
    final main = cards(view['cards'], '$path.cards', guards: guards);
    final sections = [
      for (final (j, section) in objects(view['sections']).indexed)
        cards(
          section['cards'],
          '$path.sections[$j].cards',
          guards: conditions(section, guards),
          readOnly: section['type'] != null && section['type'] != 'grid',
        ),
    ];
    final badges = <CardSpec>[];
    if (view['badges'] is List) {
      for (final badge in view['badges']) {
        final node = badge is String
            ? <String, dynamic>{'entity': badge}
            : badge;
        if (node is! Json) continue;
        final shortcut = node['type'] == 'shortcut';
        final id = label(node['entity']);
        final text = label(node['text']).trim();
        if (shortcut) {
          if (text.isEmpty && label(node['icon']).isEmpty) continue;
        } else if (id.isEmpty || (node['type'] ?? 'entity') != 'entity') {
          continue;
        }
        badges.add(
          CardSpec(
            shortcut ? '' : id,
            options: {
              ...node,
              if (shortcut) ...{
                'name': text,
                'show_name': text.isNotEmpty,
                'icon': label(node['icon'], 'mdi:flash'),
              },
              'type': 'badge',
              'visibility': conditions(node, guards),
            },
          ),
        );
      }
    }
    return (header: header, main: main, sections: sections, badges: badges);
  }
}
