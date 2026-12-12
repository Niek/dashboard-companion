import '../core/client/ha_client.dart';
import '../core/models/entity.dart';

/// The encrypted account record scopes this single layout to the selected
/// origin, user and panel. Never persist free text, entity IDs or action data.
Json? layoutPreview(Dashboard dashboard) {
  if (!dashboard.hasViews) return null;
  final view = (dashboard.config!['views'] as List).first as Json;
  if (view.containsKey('visible') ||
      view['subview'] == true ||
      view.containsKey('visibility')) {
    return null;
  }
  int remaining = 500;
  List<Json> shapes(dynamic list) {
    final result = <Json>[];
    if (list is List) {
      for (final item in list.whereType<Json>()) {
        if (--remaining < 0) break;
        if (item.containsKey('visibility') ||
            item.containsKey('conditions') ||
            item['type'] == 'conditional') {
          continue;
        }
        final grid = item['grid_options'];
        result.add({
          'type':
              const [
                'heading',
                'horizontal-stack',
                'vertical-stack',
                'grid',
              ].contains(item['type'])
              ? item['type']
              : 'tile',
          if (grid is Json && grid['columns'] is int)
            'grid_options': {'columns': grid['columns']},
          if (item['columns'] is int) 'columns': item['columns'],
          if (item['cards'] is List) 'cards': shapes(item['cards']),
        });
      }
    }
    return result;
  }

  return {
    'schema': 1,
    'views': [
      {
        if (const [
          'sections',
          'masonry',
          'sidebar',
          'panel',
        ].contains(view['type']))
          'type': view['type'],
        if (view['max_columns'] is int) 'max_columns': view['max_columns'],
        if (view['sections'] is List) 'sections': shapes(view['sections']),
        if (view['cards'] is List) 'cards': shapes(view['cards']),
      },
    ],
  };
}
