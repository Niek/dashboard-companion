import '../core/models/entity.dart';

const registryCommands = {
  'area_registry_updated': 'config/area_registry/list',
  'device_registry_updated': 'config/device_registry/list',
  'floor_registry_updated': 'config/floor_registry/list',
  'entity_registry_updated': 'config/entity_registry/list_for_display',
};

Map<String, Json> _index(dynamic items, String field) => {
  if (items is List)
    for (final item in items.whereType<Json>())
      if (item[field] is String) item[field] as String: item,
};

class RegistryStore {
  RegistryStore.from(Json metadata) {
    final display = metadata['config/entity_registry/list_for_display'];
    if (display is Json && display['entities'] is List) {
      available = true;
      entities = _index(display['entities'], 'ei');
      categories = display['entity_categories'] as Json? ?? {};
    }
    areas = _index(metadata['config/area_registry/list'], 'area_id');
    devices = _index(metadata['config/device_registry/list'], 'id');
    hasAreaData =
        metadata['config/area_registry/list'] is List &&
        metadata['config/device_registry/list'] is List;
    floors = _index(metadata['config/floor_registry/list'], 'floor_id');
  }

  bool available = false;
  late final bool hasAreaData;
  Map<String, Json> entities = {};
  Json categories = {};
  late final Map<String, Json> areas, devices, floors;
  Json? device(String id) => devices[entities[id]?['di']];
  String? area(String id) =>
      (entities[id]?['ai'] ?? device(id)?['area_id']) as String?;
  bool visible(String id) {
    final meta = entities[id];
    if (!available || meta?['hb'] == true) return false;
    final category = meta?['ec'];
    if (category == null) return true;
    final label = categories[category.toString()];
    return label is String && label != 'config' && label != 'diagnostic';
  }
}
