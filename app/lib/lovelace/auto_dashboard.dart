import '../state/entity_store.dart';
import '../state/registry_store.dart';

typedef Section = ({String name, String? floor, List<String> ids});
const domains = [
  'light',
  'climate',
  'cover',
  'switch',
  'fan',
  'media_player',
  'lock',
  'scene',
  'input_boolean',
  'sensor',
  'binary_sensor',
];
String domainOf(String id) {
  final dot = id.indexOf('.');
  return dot < 0 ? id : id.substring(0, dot);
}

int _rank(String id, EntityStore states) {
  final domain = domainOf(id);
  final index = domains.indexOf(domain);
  if (index < 0) return 100;
  if (domain == 'sensor' &&
      ![
        'temperature',
        'humidity',
      ].contains(states[id]?.attributes['device_class'])) {
    return index * 2 + 1;
  }
  return index * 2;
}

List<Section> sections(EntityStore states, RegistryStore registry) {
  final assigned = <String, List<String>>{};
  final other = <String, List<String>>{};
  for (final id in states.ids.where(registry.visible)) {
    final key = registry.area(id);
    if (key != null && registry.areas.containsKey(key)) {
      (assigned[key] ??= []).add(id);
    } else {
      (other[domainOf(id)] ??= []).add(id);
    }
  }
  String area(String id) => registry.areas[id]!['name'] as String? ?? id;
  num level(String id) =>
      registry.floors[registry.areas[id]!['floor_id']]?['level'] as num? ??
      double.infinity;
  final keys = assigned.keys.toList()
    ..sort((a, b) {
      final diff = level(a).compareTo(level(b));
      return diff != 0
          ? diff
          : area(a).toLowerCase().compareTo(area(b).toLowerCase());
    });
  // A rank depends on the sensor's device class. Reuse it only for this sort.
  final ranks = <String, int>{};
  int rank(String id) => ranks[id] ??= _rank(id, states);
  int compare(String a, String b) {
    final diff = rank(a).compareTo(rank(b));
    return diff != 0 ? diff : a.compareTo(b);
  }

  return [
    for (final id in keys)
      (
        name: area(id),
        floor:
            registry.floors[registry.areas[id]!['floor_id']]?['name']
                as String?,
        ids: assigned[id]!..sort(compare),
      ),
    for (final key
        in other.keys.toList()
          ..sort((a, b) => compare(other[a]!.first, other[b]!.first)))
      (
        name: key[0].toUpperCase() + key.substring(1).replaceAll('_', ' '),
        floor: 'Unassigned',
        ids: other[key]!..sort(compare),
      ),
  ];
}
