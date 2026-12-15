import 'dart:async';

import '../core/models/entity.dart';
import '../core/timing.dart';
import '../state/entity_store.dart';
import 'climate.dart';

/// One control can have several entry points (icon, switch, details sheet).
/// Only actions that would conflict share a guard.
String _control(String service, Json data) => switch (service) {
  'media_play' ||
  'media_pause' ||
  'media_play_pause' ||
  'media_stop' => 'playback',
  'turn_on' when data.containsKey('brightness') => 'brightness',
  'toggle' || 'turn_on' || 'turn_off' || 'set_hvac_mode' => 'power',
  'open_cover' ||
  'close_cover' ||
  'set_cover_position' ||
  'stop_cover' => 'movement',
  'lock' || 'unlock' => 'lock',
  _ => service,
};

class _Prediction {
  const _Prediction(
    this.value, {
    this.attribute,
    this.preview = true,
    this.also,
  });
  final Object value;
  final String? attribute;
  final bool preview;
  final String? also;

  Object? read(Entity e) {
    final raw = attribute == null ? e.state : e.attributes[attribute];
    return value is num ? climateReading(raw) : raw;
  }

  bool matches(Entity e) {
    final actual = read(e);
    if (value is num) {
      final tolerance = attribute == 'volume_level'
          ? .005
          : attribute == 'brightness'
          ? 1
          : .000001;
      return actual is num && (actual - (value as num)).abs() <= tolerance;
    }
    return actual == value || also != null && actual == also;
  }

  Entity display(Entity live) => !preview
      ? live
      : live.apply({
          '+': {
            if (attribute == null)
              's': value.toString()
            else
              'a': {attribute!: value},
          },
        });
}

_Prediction? _predict(String id, Entity live, String service, Json data) {
  final domain = id.split('.').first;
  if (service == 'toggle') {
    if (domain == 'script' || domain == 'climate' && live.state == 'off') {
      return null;
    }
    return _Prediction(live.state == 'off' ? 'on' : 'off');
  }
  return switch (service) {
    'media_play' => const _Prediction('playing', also: 'buffering'),
    'media_pause' => const _Prediction('paused', also: 'idle'),
    'volume_mute' => _Prediction(
      data['is_volume_muted'],
      attribute: 'is_volume_muted',
    ),
    'volume_set' => _Prediction(
      data['volume_level'],
      attribute: 'volume_level',
    ),
    'turn_on' when domain == 'light' && data['brightness'] != null =>
      _Prediction(data['brightness'], attribute: 'brightness'),
    'set_temperature' => _Prediction(
      data['temperature'],
      attribute: 'temperature',
    ),
    'set_humidity' => _Prediction(data['humidity'], attribute: 'humidity'),
    'set_hvac_mode' => _Prediction(data['hvac_mode']),
    'set_value' => _Prediction(data['value']),
    'select_option' => _Prediction(data['option']),
    'open_cover' => const _Prediction('opening', also: 'open'),
    'close_cover' => const _Prediction('closing', also: 'closed'),
    'lock' => const _Prediction('locked', preview: false),
    'unlock' => const _Prediction('unlocked', preview: false),
    _ => null,
  };
}

class _Pending {
  _Pending(this.prediction);
  final _Prediction? prediction;
  final earlier = <Object>{};
  Future<void>? sending;
  Timer? delay, deadline;
  void Function()? unwatch;
  bool visible = false, expired = false;
  void dispose() {
    delay?.cancel();
    deadline?.cancel();
    unwatch?.call();
  }
}

/// Presentation only. Permission checks, visibility and incoming deltas must
/// always use the authenticated store, never a speculative copy.
class ActionFeedback {
  ActionFeedback(this.store, this.onUnconfirmed);
  final EntityStore store;
  final void Function()? onUnconfirmed;
  final _entries = <String, Map<String, _Pending>>{};
  final _listeners = <String, Set<void Function()>>{};

  void Function() watch(String id, void Function() listener) {
    final listeners = _listeners.putIfAbsent(id, () => {});
    listeners.add(listener);
    return () {
      listeners.remove(listener);
      if (listeners.isEmpty) _listeners.remove(id);
    };
  }

  void _notify(String id) {
    for (final notify in _listeners[id]?.toList() ?? const []) {
      notify();
    }
  }

  bool visible(String id) => _entries[id]?.values.any((p) => p.visible) == true;

  Entity display(String id, Entity live) {
    final entries = _entries[id];
    if (entries == null) return live;
    for (final pending in entries.values) {
      if (!pending.expired) live = pending.prediction?.display(live) ?? live;
    }
    return live;
  }

  bool blocked(String id, String service, [Json data = const {}]) {
    final entries = _entries[id];
    if (entries == null || service == 'stop_cover') return false;
    final control = _control(service, data);
    if (control == 'power' && entries.containsKey('brightness') ||
        control == 'brightness' && entries.containsKey('power')) {
      return true;
    }
    return entries.containsKey(control) &&
        !const {
          'brightness',
          'set_temperature',
          'set_humidity',
          'set_value',
          'volume_set',
          'volume_up',
          'volume_down',
        }.contains(control);
  }

  Future<void> send(
    String id,
    String service,
    Json data,
    Future<void> Function() write, {
    bool predict = true,
  }) async {
    if (blocked(id, service, data)) return;
    final control = _control(service, data);
    final entries = _entries.putIfAbsent(id, () => {});
    final previous = entries[control];
    final live = store[id];
    final prediction = predict && live != null
        ? _predict(id, live, service, data)
        : null;
    final pending = _Pending(prediction);
    if (previous != null) {
      previous.dispose();
      pending.earlier.addAll(previous.earlier);
      if (previous.prediction case final old?) pending.earlier.add(old.value);
    }
    entries[control] = pending;
    bool current() => entries[control] == pending;
    void finish() {
      if (!current()) return;
      pending.dispose();
      entries.remove(control);
      if (entries.isEmpty) _entries.remove(id);
      _notify(id);
    }

    if (prediction?.preview != true) {
      pending.visible = true;
    } else {
      pending.delay = Timer(const Duration(milliseconds: 300), () {
        pending.visible = true;
        _notify(id);
      });
    }
    _notify(id);

    // Keep at most one absolute write in flight and send only the most recent
    // target afterwards. Relative steps and Stop must reach HA individually.
    final wait = prediction?.value is num ? previous?.sending : null;
    pending.sending = wait;
    if (wait != null) {
      try {
        await wait;
      } catch (_) {
        // The originating action reports its own failure.
      }
      if (!current()) return;
    }
    if (prediction != null && live != null) {
      var last = prediction.read(store[id] ?? live);
      pending.unwatch = store.watch(id, () {
        final next = store[id];
        if (next == null ||
            next.state == 'unavailable' ||
            next.state == 'unknown') {
          finish();
        } else if (control == 'movement' &&
            next.attributes['current_position'] !=
                live.attributes['current_position']) {
          finish();
        } else {
          final actual = prediction.read(next);
          if (actual == last) return;
          last = actual;
          if (prediction.matches(next)) {
            if (DashboardTiming.enabled) DashboardTiming.mark('actionState');
            finish();
          } else if (prediction.value is num &&
              !pending.earlier.contains(actual)) {
            // A device can clamp a target or another controller can override it.
            finish();
          }
        }
      });
      pending.deadline = Timer(const Duration(seconds: 3), () {
        pending.expired = true;
        // A slow call may still execute. Roll back the preview but keep the
        // duplicate guard until the command settles or the connection closes.
        if (pending.sending == null) {
          finish();
        } else {
          _notify(id);
        }
        onUnconfirmed?.call();
      });
    }
    try {
      pending.sending = write();
      await pending.sending;
      pending.sending = null;
      if (pending.expired ||
          prediction == null ||
          prediction.matches(live!) &&
              control != 'movement' &&
              (previous == null ||
                  previous.prediction?.value == prediction.value)) {
        finish();
      }
    } catch (_) {
      finish();
      if (!pending.expired) rethrow;
    }
  }

  void clear() {
    for (final entries in _entries.values) {
      for (final pending in entries.values) {
        pending.dispose();
      }
      entries.clear();
    }
    _entries.clear();
  }
}
