import '../core/models/entity.dart';

/// Full permitted feed. Consumers can listen to just the rows they display.
class EntityStore {
  final _entities = <String, Entity>{};
  int get length => _entities.length;
  Iterable<String> get ids => _entities.keys;
  Entity? operator [](String id) => _entities[id];

  final _listeners = <String, Set<void Function()>>{};
  void Function() watch(String id, void Function() listener) {
    final entries = _listeners.putIfAbsent(id, () => {});
    entries.add(listener);
    return () {
      entries.remove(listener);
      if (entries.isEmpty) _listeners.remove(id);
    };
  }

  void _notify(String id) {
    onUpdate?.call(id);
    final entries = _listeners[id];
    if (entries != null) {
      for (final listener in entries.toList()) {
        listener();
      }
    }
  }

  void Function(String id)? onUpdate;
  void Function()? onMembership;

  /// Commit a fully authenticated replacement feed before invoking any watcher.
  void replaceWith(EntityStore fresh) {
    final changed = {..._entities.keys, ...fresh.ids};
    _entities
      ..clear()
      ..addAll(fresh._entities);
    for (final id in changed) {
      _notify(id);
    }
    onMembership?.call();
  }

  void apply(Json event, {bool snapshot = false}) {
    final additions = event['a'] as Json? ?? const {};
    final changes = event['c'] as Json? ?? const {};
    final removals = (event['r'] as List? ?? const []).cast<String>();
    if (snapshot && !event.containsKey('a')) {
      throw const FormatException('Expected snapshot');
    }
    final next = <String, Entity>{
      for (final entry in additions.entries)
        entry.key: Entity.decode(entry.value as Json),
    };
    for (final entry in changes.entries) {
      final old = next[entry.key] ?? (snapshot ? null : _entities[entry.key]);
      if (old == null) throw const FormatException('Missing baseline');
      next[entry.key] = old.apply(entry.value as Json);
    }
    final removed = snapshot
        ? [..._entities.keys.where((id) => !next.containsKey(id)), ...removals]
        : removals;
    final membership =
        snapshot ||
        removed.isNotEmpty ||
        next.keys.any((id) => !_entities.containsKey(id));
    _entities.addAll(next);
    for (final id in removed) {
      _entities.remove(id);
    }
    if (onUpdate != null || _listeners.isNotEmpty) {
      for (final id in {...removed, ...next.keys}) {
        _notify(id);
      }
    }
    if (membership) onMembership?.call();
  }
}
