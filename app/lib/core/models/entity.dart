typedef Json = Map<String, dynamic>;

class Entity {
  Entity._(
    this.state,
    this.attributes,
    this.context,
    this.changed,
    this.updated,
  );

  final String state;
  final Json attributes;
  final Json context;
  final num changed;
  final num updated;

  static Json _context(dynamic value) =>
      value is String ? {'id': value} : value as Json;

  factory Entity.decode(Json data) => Entity._(
    data['s'] as String,
    Map.unmodifiable(data['a'] as Json? ?? const {}),
    Map.unmodifiable(_context(data['c'])),
    data['lc'] as num,
    (data['lu'] ?? data['lc']) as num,
  );

  Entity apply(Json change) {
    final plus = change['+'] as Json? ?? const {};
    final removed = change['-']?['a'] as List? ?? const [];
    final attrs = plus['a'] as Json?;
    return Entity._(
      plus['s'] as String? ?? state,
      attrs == null && removed.isEmpty
          ? attributes
          : Map.unmodifiable(
              {...attributes, ...?attrs}
                ..removeWhere((key, _) => removed.contains(key)),
            ),
      plus.containsKey('c')
          ? Map.unmodifiable({...context, ..._context(plus['c'])})
          : context,
      plus['lc'] as num? ?? changed,
      (plus['lu'] ?? plus['lc'] ?? updated) as num,
    );
  }
}
