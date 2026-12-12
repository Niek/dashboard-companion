import 'dart:convert';

import '../core/models/entity.dart';
import '../state/entity_store.dart';
import '../state/registry_store.dart';
import 'action_runner.dart';
import 'auto_dashboard.dart';
import 'visibility.dart';

typedef _Rule = bool Function(String id, Entity entity, RegistryStore registry);
typedef _Include = ({_Rule matches, Json options, _Sort sort});

Never _unsupported() =>
    throw const FormatException('Unsupported auto-entities configuration');

Json _map(dynamic value) => value is Json ? value : _unsupported();
List _list(dynamic value) => value is List ? value : _unsupported();

/// Compile every rule up front. Ignoring even one exclusion could expose
/// entities the dashboard author deliberately omitted.
class AutoEntities {
  AutoEntities._(this.source);
  final Json source;
  final _fixed = <Json>[];
  String? template;
  List<Json>? _rendered;
  bool get ready => template == null || _rendered != null;
  bool _received = false;
  bool get waiting => !ready && !_received;
  final _include = <_Include>[];
  final _exclude = <_Rule>[];
  late final _Sort _sort;
  late final Json card;
  late final String parameter;
  bool _needsAreas = false;
  final _visibility = <String>{};

  static AutoEntities? parse(Json source) {
    try {
      return AutoEntities._(source).._parse();
    } on FormatException {
      return null;
    }
  }

  void _parse() {
    card = {
      'type': 'entities',
      if (source.containsKey('card')) ..._map(source['card']),
    };
    final param = source['card_param'] ?? 'entities';
    final cards = param == 'cards';
    if (cards
        ? !const [
            'grid',
            'horizontal-stack',
            'vertical-stack',
          ].contains(card['type'])
        : param != 'entities' || card['type'] != 'entities') {
      _unsupported();
    }
    parameter = param;
    if (card.containsKey(parameter) ||
        source.containsKey('conditions') ||
        !const [null, true, false, 'entity'].contains(source['unique']) ||
        (source.containsKey('show_empty') && source['show_empty'] is! bool) ||
        (source.containsKey('else') &&
            _map(source['else'])['type'] is! String) ||
        !source.containsKey('filter') && !source.containsKey('entities')) {
      _unsupported();
    }
    void validate(Json options) {
      if (cards) _visibility.addAll(dependencies(options['visibility']));
      if (dynamicValue(options) ||
          options.containsKey('conditions') ||
          options.containsKey('eval_js') ||
          (cards &&
              !const [
                'tile',
                'button',
                'entity',
                'shortcut',
                'picture-entity',
                'media-control',
                'custom:mini-media-player',
              ].contains(options['type']))) {
        _unsupported();
      }
    }

    for (final item in _list(source['entities'] ?? const [])) {
      final row = item is String
          ? <String, dynamic>{'entity': item.trim()}
          : _map(item);
      validate(row);
      if (row['entity'] is! String) _unsupported();
      _fixed.add(row);
    }
    final filter = source.containsKey('filter')
        ? _map(source['filter'])
        : const <String, dynamic>{};
    if (filter.keys.any(
      (key) => !const ['include', 'exclude', 'template'].contains(key),
    )) {
      _unsupported();
    }
    if (filter.containsKey('template')) {
      final value = filter['template'];
      if (value is! String ||
          value.contains('[[[') ||
          !(value.contains('{{') || value.contains('{%'))) {
        _unsupported();
      }
      template = value;
    }
    for (final item in _list(
      filter.containsKey('include') ? filter['include'] : const [],
    )) {
      final fields = {..._map(item)};
      final options = _map(
        fields.remove('options') ?? const <String, dynamic>{},
      );
      validate(options);
      if (options.containsKey('entity') &&
          options['entity'] != 'this.entity_id') {
        _unsupported();
      }
      final sort = _Sort(fields.remove('sort'));
      _include.add((matches: _rule(fields), options: options, sort: sort));
    }
    for (final item in _list(
      filter.containsKey('exclude') ? filter['exclude'] : const [],
    )) {
      _exclude.add(_rule(_map(item)));
    }
    _sort = _Sort(source['sort']);
  }

  // The template can reference the entire card through variables.config.
  void retainRender(AutoEntities previous) {
    if (previous._rendered != null &&
        jsonEncode(source) == jsonEncode(previous.source)) {
      _rendered = previous._rendered;
    }
  }

  /// A failed or partial render must not look like a confirmed empty list.
  void updateTemplate(Object? result) {
    _received = true;
    _rendered = null;
    try {
      if (result is String) {
        final text = result.trim();
        result = text.startsWith('[')
            ? jsonDecode(text)
            : text.split(RegExp(r'[\s,]+')).where((s) => s.isNotEmpty).toList();
      }
      final rows = <Json>[];
      for (final item in _list(result)) {
        final row = item is String
            ? <String, dynamic>{'entity': item.trim()}
            : _map(item);
        // A picture has no entity of its own. Use only its explicit
        // more-info target for visibility and a read-only detail sheet.
        final tap = row['tap_action'];
        final picture = parameter == 'cards' && row['type'] == 'picture';
        final id = picture
            ? (tap is Json && tap['action'] == 'more-info' && validAction(tap)
                  ? tap['entity']
                  : null)
            : row['entity'];
        if (id is! String ||
            !RegExp(r'^[a-z0-9_]+\.[a-z0-9_]+$').hasMatch(id) ||
            dynamicValue(row) ||
            row.containsKey('eval_js') ||
            row.containsKey('conditions') ||
            (parameter == 'cards' &&
                !const [
                  'tile',
                  'entity',
                  'button',
                  'shortcut',
                  'picture',
                  'picture-entity',
                  'media-control',
                  'custom:mini-media-player',
                ].contains(row['type']))) {
          _unsupported();
        }
        // A rendered row can include content derived from entity state.
        // It must never introduce a new writable action.
        rows.add({...row, 'entity': id, 'read_only': true});
      }
      _rendered = rows;
    } on FormatException {
      // Leave the card unavailable until the next successful render.
    }
  }

  Iterable<Json> get _explicit => _fixed.followedBy(_rendered ?? const []);

  _Rule _rule(Json fields) {
    if (fields.isEmpty) _unsupported();
    final rules = [
      for (final field in fields.entries)
        _condition(field.key.trim().split(' ').first, field.value),
    ];
    return (id, e, r) => rules.every((rule) => rule(id, e, r));
  }

  _Rule _condition(String key, dynamic value) {
    if (key == 'not') {
      final rule = _rule(_map(value));
      return (id, e, r) => !rule(id, e, r);
    }
    if (key == 'or' || key == 'and') {
      final rules = [for (final item in _list(value)) _rule(_map(item))];
      if (rules.isEmpty) _unsupported();
      return (id, e, r) => key == 'or'
          ? rules.any((rule) => rule(id, e, r))
          : rules.every((rule) => rule(id, e, r));
    }
    if (key == 'attributes') {
      final attributes = _map(value);
      if (attributes.isEmpty) _unsupported();
      final tests = [
        for (final entry in attributes.entries)
          (entry.key.split(' ').first.split(':'), _matcher(entry.value)),
      ];
      return (id, e, r) => tests.every((t) => t.$2(_attribute(e, t.$1)));
    }
    final matches = _matcher(value);
    if (key == 'area') _needsAreas = true;
    return switch (key) {
      'domain' => (id, e, r) => matches(domainOf(id)),
      'entity_id' => (id, e, r) => matches(id),
      'state' => (id, e, r) => matches(e.state),
      'name' => (id, e, r) => matches(e.attributes['friendly_name']),
      'area' => (id, e, r) {
        final area = r.areas[r.area(id)];
        return area != null &&
            (matches(area['area_id']) || matches(area['name']));
      },
      _ => _unsupported(),
    };
  }

  bool available(RegistryStore registry) =>
      registry.available && (!_needsAreas || registry.hasAreaData);

  // Only membership and ordering affect layout. Mounted rows watch their
  // own values, including changes unrelated to these filters.
  bool affected(
    String id,
    Entity? before,
    Entity? after,
    RegistryStore registry,
  ) {
    if (_visibility.contains(id)) return true;
    if (!registry.visible(id)) return false;
    bool matches(_Rule rule, Entity? e) => e != null && rule(id, e, registry);
    var candidate = _explicit.any((row) => row['entity'] == id);
    for (final filter in _include) {
      final hit = matches(filter.matches, after);
      if (hit != matches(filter.matches, before)) return true;
      if (hit && filter.sort.key(id, before!) != filter.sort.key(id, after!)) {
        return true;
      }
      candidate |= hit;
    }
    return candidate &&
        (_visibility.contains('this.entity_id') ||
            before == null ||
            after == null ||
            _sort.key(id, before) != _sort.key(id, after) ||
            _exclude.any(
              (rule) => matches(rule, before) != matches(rule, after),
            ));
  }

  Json? resolve(EntityStore store, RegistryStore registry) {
    bool visible(String id) => registry.visible(id) && store[id] != null;
    final rows = [
      for (final row in _explicit)
        if (visible(row['entity'])) row,
    ];
    for (final filter in _include) {
      final matches = [
        for (final id in store.ids)
          if (registry.visible(id) && filter.matches(id, store[id]!, registry))
            <String, dynamic>{'entity': id},
      ];
      filter.sort.order(matches, store);
      for (final row in filter.sort.page(matches)) {
        final id = row['entity'] as String;
        rows.add({...row, ..._options(filter.options, id)});
      }
    }
    rows.removeWhere((row) {
      final id = row['entity'] as String;
      return _exclude.any((rule) => rule(id, store[id]!, registry));
    });
    _sort.order(rows, store);
    final unique = source['unique'];
    if (unique == true || unique == 'entity') {
      final seen = <String>{};
      rows.removeWhere(
        (row) =>
            !seen.add(unique == 'entity' ? row['entity'] : jsonEncode(row)),
      );
    }
    final results = _sort.page(rows).toList();
    if (results.isEmpty &&
        (source['else'] != null || source['show_empty'] == false)) {
      return source['else'] as Json?;
    }
    return {...card, parameter: results};
  }
}

Json _options(Json options, String id) {
  dynamic substitute(dynamic value) => switch (value) {
    String s => s.replaceAll('this.entity_id', id),
    Json m => m.map((key, v) => MapEntry(key, substitute(v))),
    List items => items.map(substitute).toList(),
    _ => value,
  };
  return options.map((key, v) => MapEntry(key, substitute(v)));
}

dynamic _attribute(Entity e, List<String> path) {
  dynamic value = e.attributes;
  for (final key in path) {
    if (value is List) {
      final index = int.tryParse(key);
      if (index == null || index < 0 || index >= value.length) return null;
      value = value[index];
    } else if (value is Json) {
      value = value[key];
    } else {
      return null;
    }
  }
  return value;
}

bool Function(dynamic) _matcher(dynamic pattern) {
  if (pattern is num || pattern is bool) return (value) => value == pattern;
  if (pattern is! String ||
      dynamicValue(pattern) ||
      pattern.startsWith(r'$$') ||
      pattern.startsWith('/') ||
      pattern.endsWith(' ago')) {
    _unsupported();
  }
  final op = RegExp(r'^(<=|>=|==|!=|<|>|=|!)').firstMatch(pattern)?[0];
  if (op != null) {
    final limit = num.tryParse(pattern.substring(op.length));
    if (limit == null || !limit.isFinite) _unsupported();
    return (value) {
      final n = num.tryParse('$value');
      if (n == null || !n.isFinite) return false;
      return switch (op) {
        '<' => n < limit,
        '>' => n > limit,
        '<=' => n <= limit,
        '>=' => n >= limit,
        '!=' || '!' => n != limit,
        _ => n == limit,
      };
    };
  }
  if (pattern.contains('*')) {
    final glob = RegExp(
      '^${pattern.split('*').map(RegExp.escape).join('.*')}\$',
    );
    return (value) => value is String && glob.hasMatch(value);
  }
  return (value) => value == pattern;
}

class _Sort {
  _Sort(dynamic raw) : config = _map(raw ?? const <String, dynamic>{}) {
    if (!const [
          null,
          'none',
          'domain',
          'entity_id',
          'name',
          'friendly_name',
          'state',
          'attribute',
          'last_changed',
          'last_updated',
        ].contains(config['method']) ||
        config.entries.any(
          (e) => switch (e.key) {
            'method' => false,
            'reverse' || 'ignore_case' || 'numeric' => e.value is! bool,
            'first' || 'count' => e.value is! int || e.value < 0,
            'attribute' => e.value is! String,
            _ => true,
          },
        )) {
      _unsupported();
    }
    if (config['method'] == 'attribute') {
      if (config['attribute'] is! String) _unsupported();
      path = (config['attribute'] as String).split(':');
    }
  }

  final Json config;
  late final List<String> path;
  Object? key(String id, Entity e) => switch (config['method']) {
    'domain' => domainOf(id),
    'entity_id' => id,
    'name' ||
    'friendly_name' => e.attributes['friendly_name'] ?? id.split('.').last,
    'state' => e.state,
    'attribute' => _attribute(e, path),
    'last_changed' => e.changed,
    'last_updated' => e.updated,
    _ => null,
  };

  void order(List<Json> rows, EntityStore store) {
    if (config['method'] == null || config['method'] == 'none') return;
    final numeric =
        config['numeric'] == true ||
        const ['last_changed', 'last_updated'].contains(config['method']);
    final indexed = rows.indexed.toList();
    final keys = {
      for (final id in rows.map((row) => row['entity'] as String))
        id: key(id, store[id]!),
    };
    int compare(Object? a, Object? b) {
      if (a == b) return 0;
      if (a == null) return 1;
      if (b == null) return -1;
      if (numeric) {
        final x = num.tryParse('$a'), y = num.tryParse('$b');
        if (x != null && y != null) return x.compareTo(y);
        if (x != y) return x == null ? 1 : -1;
      }
      String text(Object v) =>
          config['ignore_case'] == true ? '$v'.toLowerCase() : '$v';
      return text(a).compareTo(text(b));
    }

    indexed.sort((a, b) {
      final diff = compare(keys[a.$2['entity']], keys[b.$2['entity']]);
      if (diff == 0) return a.$1.compareTo(b.$1);
      return config['reverse'] == true ? -diff : diff;
    });
    rows.setAll(0, indexed.map((entry) => entry.$2));
  }

  Iterable<Json> page(List<Json> rows) {
    final rest = rows.skip(config['first'] ?? 0);
    return config['count'] == null ? rest : rest.take(config['count']);
  }
}
