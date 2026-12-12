import '../core/models/entity.dart';
import '../state/entity_store.dart';
import '../state/registry_store.dart';
import 'auto_dashboard.dart';

// Home Assistant's areas strategy uses these keys for per-room display options.
const _groups = {
  'lights': 'Lights',
  'covers': 'Covers',
  'climate': 'Climate',
  'media_players': 'Media players',
  'security': 'Security',
  'actions': 'Actions',
  'others': 'Other',
};

String? _group(String id, Entity entity) => switch (domainOf(id)) {
  'light' => 'lights',
  'cover' => 'covers',
  'binary_sensor'
      when const [
        'door',
        'garage_door',
        'window',
      ].contains(entity.attributes['device_class']) =>
    'covers',
  'climate' || 'humidifier' || 'water_heater' || 'fan' => 'climate',
  'media_player' => 'media_players',
  'alarm_control_panel' || 'lock' || 'camera' => 'security',
  'script' || 'scene' || 'automation' => 'actions',
  'vacuum' ||
  'lawn_mower' ||
  'image' ||
  'valve' ||
  'switch' ||
  'button' ||
  'input_boolean' ||
  'input_button' ||
  'select' ||
  'number' ||
  'input_select' ||
  'input_number' ||
  'counter' ||
  'timer' ||
  'timer_list' => 'others',
  _ => null,
};

bool _display(dynamic options, {bool allowHidden = true}) =>
    options is Json &&
    options.entries.every(
      (e) =>
          (e.key == 'order' || allowHidden && e.key == 'hidden') &&
          e.value is List &&
          (e.value as List).every((id) => id is String),
    );

bool _areaOptions(dynamic options) {
  if (options is! Json) return false;
  return options.entries.every(
    (e) => switch (e.key) {
      'card_size' => e.value == 'small' || e.value == 'large',
      'groups_options' =>
        e.value is Json &&
            (e.value as Json).entries.every(
              (group) =>
                  _groups.containsKey(group.key) && _display(group.value),
            ),
      _ => false,
    },
  );
}

/// Apply preferences only to existing candidates. An order list must never
/// introduce a hidden entity, an inaccessible entity or one from another room.
Iterable<String> _displayed(Iterable<String> ids, Json? options) sync* {
  final remaining = ids.toSet();
  remaining.removeAll(options?['hidden'] ?? const []);
  for (final id in options?['order'] ?? const []) {
    if (remaining.remove(id)) yield id;
  }
  yield* remaining;
}

class AreasDashboard {
  AreasDashboard._(this._strategy);
  final Json _strategy;

  static AreasDashboard? parse(Json? config) {
    if (config == null ||
        config.keys.any((key) => key != 'strategy' && key != 'title')) {
      return null;
    }
    final strategy = config['strategy'];
    if (strategy is! Json || strategy['type'] != 'areas') return null;
    for (final entry in strategy.entries) {
      final value = entry.value;
      final valid = switch (entry.key) {
        'type' => true,
        'areas_display' => _display(value),
        'floors_display' => _display(value, allowHidden: false),
        'areas_options' => value is Json && value.values.every(_areaOptions),
        _ => false,
      };
      if (!valid) return null;
    }
    return AreasDashboard._(strategy);
  }

  List<Json> views(String path, EntityStore states, RegistryStore registry) {
    if (!registry.available) return [];
    final rooms = <String, Map<String, List<String>>>{};
    for (final id in states.ids.where(registry.visible)) {
      final area = registry.area(id);
      if (area == null || !registry.areas.containsKey(area)) continue;
      final group = _group(id, states[id]!);
      if (group == null) continue;
      final groups = rooms[area] ??= {};
      (groups[group] ??= []).add(id);
    }

    final floors = <String?, List<Json>>{};
    final details = <Json>[];
    for (final id in _displayed(
      registry.areas.keys,
      _strategy['areas_display'],
    )) {
      final area = registry.areas[id]!;
      final name = area['name'] ?? id;
      final options = _strategy['areas_options']?[id];
      final cards = <Json>[];
      for (final group in _groups.entries) {
        final ids = rooms[id]?[group.key];
        if (ids == null) continue;
        final display = options?['groups_options']?[group.key];
        final tiles = _displayed(ids, display).map(_tile).toList();
        if (tiles.isEmpty) continue;
        cards.add({
          'type': 'grid',
          'cards': [
            {'type': 'heading', 'heading': group.value},
            ...tiles,
          ],
        });
      }
      final badges = [
        for (final sensor in [
          area['temperature_entity_id'],
          area['humidity_entity_id'],
        ])
          if (sensor is String &&
              states[sensor] != null &&
              registry.visible(sensor))
            {'type': 'entity', 'entity': sensor},
      ];
      final viewPath = 'areas-$id';
      details.add({
        'path': viewPath,
        'title': name,
        'subview': true,
        'type': 'sections',
        'max_columns': cards.length.clamp(1, 3),
        'badges': badges,
        'sections': [...cards, if (cards.isEmpty && badges.isEmpty) _emptyRoom],
      });
      final floor = area['floor_id'];
      final buttons =
          floors[registry.floors.containsKey(floor) ? floor : null] ??= [];
      buttons.add({
        'type': 'button',
        'name': name,
        'icon': area['icon'] ?? 'mdi:home-outline',
        'vertical': false,
        if (options?['card_size'] != 'large') 'grid_options': {'columns': 6},
        'tap_action': {
          'action': 'navigate',
          'navigation_path': '/$path/$viewPath',
        },
      });
    }
    if (details.isEmpty) return [];
    final ordered = _displayed(
      registry.floors.keys,
      _strategy['floors_display'],
    );
    return [
      {
        'path': 'home',
        'type': 'sections',
        'max_columns': floors.length,
        'sections': [
          for (final floor in [...ordered, null])
            if (floors.containsKey(floor))
              {
                'type': 'grid',
                'cards': [
                  if (floor != null || floors.length > 1)
                    {
                      'type': 'heading',
                      'heading':
                          registry.floors[floor]?['name'] ?? 'Other areas',
                    },
                  ...floors[floor]!,
                ],
              },
        ],
      },
      ...details,
    ];
  }
}

const Json _emptyRoom = {
  'type': 'grid',
  'cards': [
    {'type': 'heading', 'heading': 'No visible entities.'},
  ],
};

Json _tile(String id) => {
  'type': switch (domainOf(id)) {
    'media_player' => 'media-control',
    'camera' || 'image' => 'picture-entity',
    _ => 'tile',
  },
  'entity': id,
  if (id.startsWith('light.'))
    'features': [
      {'type': 'light-brightness'},
    ],
  if (id.startsWith('cover.'))
    'features': [
      {'type': 'cover-open-close'},
    ],
};
