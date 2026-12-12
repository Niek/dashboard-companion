import '../core/models/entity.dart';
import '../state/entity_store.dart';

/// Unknown conditions stay unresolved, even under negation.
class VisibilityRules {
  VisibilityRules(this.states, this.user, this.width);
  final EntityStore states;
  final String? user;
  final double width;

  bool allows(dynamic rules) => rules == null || _group(rules, 'and') == true;

  bool? _group(dynamic list, String op) {
    if (list is! List) return null;
    final results = list.map(_check).toList();
    if (results.contains(null)) return null;
    return switch (op) {
      'and' => !results.contains(false),
      'or' => results.contains(true),
      'not' => !results.contains(true),
      _ => null,
    };
  }

  bool? _check(dynamic rule) {
    // Runtime guards can retire a generated row while its detail sheet is open.
    if (rule is bool Function()) return rule();
    if (rule is! Json) return null;
    switch (rule['condition'] ??
        (rule.containsKey('entity') ? 'state' : null)) {
      case 'and' || 'or' || 'not':
        return _group(rule['conditions'], rule['condition']);
      case 'user':
        final users = rule['users'];
        return user != null && users is List ? users.contains(user) : null;
      case 'screen':
        final query = rule['media_query'];
        if (query is! String) return null;
        var valid = true;
        for (final clause in query.split(RegExp(r'\s+and\s+'))) {
          final match = RegExp(r'^\((min|max)-width:\s*(\d+(?:\.\d+)?)px\)$')
              .firstMatch(clause.trim());
          if (match == null) return null;
          final value = double.parse(match[2]!);
          valid &= match[1] == 'min' ? width >= value : width <= value;
        }
        return valid;
      case 'state' || 'numeric_state':
        final id = rule['entity'];
        if (id is! String || rule.containsKey('attribute')) return null;
        final state = states[id]?.state;
        if (state == null) return null;
        if (rule['condition'] != 'numeric_state') {
          final positive = rule.containsKey('state');
          if (positive == rule.containsKey('state_not')) return null;
          final expect = positive ? rule['state'] : rule['state_not'];
          if (expect is String) return positive == (state == expect);
          if (expect is List && expect.every((v) => v is String)) {
            return positive == expect.contains(state);
          }
          return null;
        }
        final number = num.tryParse(state);
        final low = rule['above'], high = rule['below'];
        if (number == null ||
            !number.isFinite ||
            (low == null && high == null) ||
            (low != null && low is! num) ||
            (high != null && high is! num)) {
          return null;
        }
        return (low == null || number > low) && (high == null || number < high);
      default:
        return null;
    }
  }
}

Set<String> dependencies(dynamic rules) => {
  if (rules is List)
    for (final rule in rules.whereType<Json>()) ...{
      if (rule['entity'] is String) rule['entity'] as String,
      ...dependencies(rule['conditions']),
    },
};
