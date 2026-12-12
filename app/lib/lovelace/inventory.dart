import '../core/models/entity.dart';

import 'card_normalizer.dart';

/// Count source nodes, never entity IDs, action payloads, names or URLs.
class Inventory {
  final _counts = <String, Map<String, int>>{};
  int dashboards = 0;
  int cards = 0;
  int maxDepth = 0;

  void _count(String group, dynamic key) {
    final label =
        key is String &&
            RegExp(r'^(custom:)?[a-z][a-z0-9_-]{0,70}$').hasMatch(key)
        ? key
        : 'unknown';
    (_counts[group] ??= {}).update(label, (n) => n + 1, ifAbsent: () => 1);
  }

  void add(Json input) {
    final config = input['data']?['config'] ?? input;
    if (config is! Json ||
        !(config['views'] is List || config['strategy'] is Json)) {
      throw const FormatException('Expected a dashboard configuration');
    }
    dashboards++;
    final normalizer = CardNormalizer()..dashboard(config);
    for (final entry in normalizer.entries) {
      _count('support', entry.support.name);
      final depth = entry.depth;
      cards++;
      if (depth > maxDepth) maxDepth = depth;
      _count('cards', entry.original);
      _count('nesting', 'depth_$depth');
    }
    _walk(config);
  }

  void _walk(dynamic node, {bool rule = false}) {
    if (node is List) {
      for (final child in node) {
        _walk(child, rule: rule);
      }
      return;
    }
    if (node is! Json) return;
    if (rule) {
      _count(
        'conditions',
        node['condition'] ?? (node.containsKey('entity') ? 'state' : null),
      );
    }
    for (final entry in node.entries) {
      final key = entry.key;
      final value = entry.value;
      if (const {
        'tap_action',
        'hold_action',
        'double_tap_action',
        'icon_tap_action',
        'icon_hold_action',
        'icon_double_tap_action',
      }.contains(key)) {
        _count('gestures', key);
        _count('actions', value is Json ? value['action'] : null);
      } else if (key == 'strategy' && value is Json) {
        _count('strategies', value['type']);
      } else if (key == 'visibility' ||
          key == 'conditions' ||
          key == 'visible') {
        _count('visibility', key);
        _walk(value, rule: true);
      } else if (key == 'features' && value is List) {
        for (final feature in value.whereType<Json>()) {
          _count('features', feature['type']);
          _walk(feature);
        }
      } else if (const {
        'cards',
        'card',
        'header',
        'footer',
        'else',
        'views',
        'sections',
        'badges',
        'elements',
        'chips',
        'entities',
        'rows',
        'items',
        'view_layout',
        'cards_options',
      }.contains(key)) {
        _walk(value);
      }
    }
  }

  Json report() => {
    'dashboards': dashboards,
    'totalCards': cards,
    'maxDepth': maxDepth,
    for (final group in _counts.entries)
      group.key: Map.fromEntries(
        group.value.entries.toList()..sort(
          (a, b) => b.value != a.value
              ? b.value.compareTo(a.value)
              : a.key.compareTo(b.key),
        ),
      ),
  };
}
