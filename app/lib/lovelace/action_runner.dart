import '../core/client/ha_client.dart';
import '../core/models/entity.dart';
import 'action_feedback.dart';
import 'auto_dashboard.dart';
import 'climate.dart';
import 'visibility.dart';

const _defaultToggles = {
  'light',
  'switch',
  'fan',
  'input_boolean',
  'humidifier',
  'climate',
};

// Support configured toggles without turning an ordinary icon tap into
// a script run or a change to an automation's enabled state.
const toggles = {..._defaultToggles, 'script', 'automation'};

enum Tap { none, info, toggle }

const gestures = {
  'tap_action',
  'double_tap_action',
  'hold_action',
  'icon_tap_action',
  'icon_double_tap_action',
  'icon_hold_action',
};

bool dynamicValue(dynamic value) {
  if (value is String) return ['{{', '{%', '[[['].any(value.contains);
  if (value is List) return value.any(dynamicValue);
  if (value is Json) {
    return value.keys.any(dynamicValue) || value.values.any(dynamicValue);
  }
  return false;
}

Uri? externalUrl(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      !uri.isScheme('https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

bool validAction(dynamic raw) {
  if (raw is! Json || dynamicValue(raw)) return false;
  final confirmation = raw['confirmation'];
  if (raw.containsKey('confirmation') &&
      confirmation is! bool &&
      (confirmation is! Json ||
          (confirmation['text'] != null && confirmation['text'] is! String))) {
    return false;
  }
  bool fields(List<String> names) => raw.keys.every(
    (key) => ['action', 'confirmation', ...names].contains(key),
  );
  switch (raw['action']) {
    case 'none' || 'toggle':
      return fields([]);
    case 'more-info':
      return fields(['entity']) &&
          (!raw.containsKey('entity') || raw['entity'] is String);
    case 'navigate':
      return fields(['navigation_path']) && raw['navigation_path'] is String;
    case 'url':
      return fields(['url_path']) && externalUrl(raw['url_path']) != null;
    case 'perform-action' || 'call-service':
      final legacy = raw['action'] == 'call-service';
      final key = legacy ? 'service' : 'perform_action';
      final service = raw[key];
      final target = raw['target'];
      if (raw.containsKey('target') &&
          (target is! Json ||
              target.isEmpty ||
              target.keys.any(
                (k) => ![
                  'entity_id',
                  'area_id',
                  'device_id',
                  'floor_id',
                  'label_id',
                ].contains(k),
              ) ||
              target.values.any(
                (v) =>
                    !(v is String && v.isNotEmpty ||
                        v is List &&
                            v.isNotEmpty &&
                            v.every((id) => id is String && id.isNotEmpty)),
              ))) {
        return false;
      }
      return fields([key, 'target', 'data', if (legacy) 'service_data']) &&
          service is String &&
          RegExp(r'^[a-z0-9_]+[.][a-z0-9_]+$').hasMatch(service) &&
          !(raw.containsKey('data') && raw.containsKey('service_data')) &&
          (!raw.containsKey('data') || raw['data'] is Json) &&
          (!raw.containsKey('service_data') || raw['service_data'] is Json);
    default:
      return false;
  }
}

class CardSpec {
  CardSpec(this.id, {this.options = const {}, this.inheritedReadOnly = false});
  final String id;
  final Json options;
  final bool inheritedReadOnly;
  String get feedbackId => id.isEmpty ? options.toString() : id;
  bool get readOnly =>
      inheritedReadOnly ||
      options['read_only'] == true ||
      !const [
        'tile',
        'entities',
        'entity',
        'shortcut',
        'button',
        'badge',
        'picture',
        'picture-entity',
        'media-control',
        'weather-forecast',
        'heading',
      ].contains(options['type'] ?? 'tile');
  bool visible(VisibilityRules rules) => rules.allows(options['visibility']);
  Json? action(String field) {
    if (readOnly) {
      if (options.containsKey(field) &&
          (!validAction(options[field]) ||
              options[field]['action'] == 'none')) {
        return null;
      }
      return field.endsWith('tap_action') &&
              !field.contains('double') &&
              id.isNotEmpty
          ? {'action': 'more-info'}
          : null;
    }
    if (options.containsKey(field)) {
      final raw = options[field];
      return validAction(raw) && raw['action'] != 'none' ? raw as Json : null;
    }
    if (field != 'tap_action' && field != 'icon_tap_action' || id.isEmpty) {
      return null;
    }
    final toggle =
        field == 'icon_tap_action' &&
        ['tile', 'entities'].contains(options['type'] ?? 'tile') &&
        _defaultToggles.contains(domainOf(id));
    return {'action': toggle ? 'toggle' : 'more-info'};
  }

  Tap tap({required bool icon}) =>
      switch (action(icon ? 'icon_tap_action' : 'tap_action')?['action']) {
        'toggle' when toggles.contains(domainOf(id)) => Tap.toggle,
        'more-info' => Tap.info,
        _ => Tap.none,
      };
}

bool allowedService(String id, Entity entity, String service, Json data) {
  final domain = domainOf(id);
  final attrs = entity.attributes;
  if (entity.state == 'unavailable') return false;
  if (domain == 'climate') {
    if (service == 'toggle') {
      return data.isEmpty &&
          hasClimateFeature(entity, 128 | 256) &&
          hvacModes(entity).contains('off');
    }
    if (service == 'set_hvac_mode') {
      return data.length == 1 && hvacModes(entity).contains(data['hvac_mode']);
    }
  }
  if (domain == 'climate' || domain == 'humidifier' && service != 'toggle') {
    final target = ClimateTarget.from(domain, entity);
    return target != null &&
        service == target.service &&
        data.length == 1 &&
        target.accepts(data[target.field]);
  }
  if (domain == 'media_player') {
    final features = attrs['supported_features'];
    if (features is! int ||
        features < 0 ||
        !const [
          'playing',
          'buffering',
          'paused',
          'idle',
          'on',
        ].contains(entity.state)) {
      return false;
    }
    // Home Assistant MediaPlayerEntityFeature flags. Recheck on dispatch,
    // including the current playback state and the whole service payload.
    bool has(int bit) => features & bit != 0;
    final playing = entity.state == 'playing' || entity.state == 'buffering';
    if (service == 'volume_set') {
      final level = data['volume_level'];
      return has(4) &&
          data.length == 1 &&
          level is num &&
          level.isFinite &&
          level >= 0 &&
          level <= 1;
    }
    if (service == 'volume_mute') {
      return has(8) && data.length == 1 && data['is_volume_muted'] is bool;
    }
    if (data.isNotEmpty) return false;
    return switch (service) {
      'media_previous_track' => has(16),
      'media_next_track' => has(32),
      'media_pause' => playing && has(1),
      'media_play' => !playing && has(16384),
      'media_stop' => (playing || entity.state == 'paused') && has(4096),
      'volume_down' || 'volume_up' => has(1024),
      _ => false,
    };
  }
  if (service == 'toggle') {
    return data.isEmpty &&
        toggles.contains(domain) &&
        ['on', 'off'].contains(entity.state);
  }
  if (service == 'set_cover_position' && domain == 'cover') {
    final v = data['position'];
    return data.length == 1 &&
        v is int &&
        v >= 0 &&
        v <= 100 &&
        attrs['supported_features'] is int &&
        (attrs['supported_features'] as int) & 4 != 0;
  }
  if (service == 'turn_on' && domain == 'light' && data['brightness'] is int) {
    final value = data['brightness'] as int;
    return data.length == 1 &&
        value >= 1 &&
        value <= 255 &&
        attrs['supported_color_modes'] is List &&
        (attrs['supported_color_modes'] as List).any(
          const [
            'brightness',
            'color_temp',
            'hs',
            'xy',
            'rgb',
            'rgbw',
            'rgbww',
            'white',
          ].contains,
        );
  }
  if (service == 'set_value' && ['input_number', 'number'].contains(domain)) {
    final value = data['value'];
    return data.length == 1 &&
        value is num &&
        value.isFinite &&
        attrs['min'] is num &&
        attrs['max'] is num &&
        value >= attrs['min'] &&
        value <= attrs['max'];
  }
  if (service == 'select_option' &&
      ['input_select', 'select'].contains(domain)) {
    return data.length == 1 &&
        data['option'] is String &&
        attrs['options'] is List &&
        (attrs['options'] as List).contains(data['option']);
  }
  if (data.isNotEmpty) return false;
  return switch (domain) {
    'button' || 'input_button' => service == 'press',
    'scene' || 'script' => service == 'turn_on',
    'lock' =>
      attrs['code_format'] == null &&
          ((entity.state == 'locked' && service == 'unlock') ||
              (entity.state == 'unlocked' && service == 'lock')),
    'cover' => switch (service) {
      'open_cover' =>
        (attrs['supported_features'] is int &&
            (attrs['supported_features'] as int) & 1 != 0),
      'close_cover' =>
        (attrs['supported_features'] is int &&
            (attrs['supported_features'] as int) & 2 != 0),
      'stop_cover' =>
        (attrs['supported_features'] is int &&
            (attrs['supported_features'] as int) & 8 != 0),
      _ => false,
    },
    _ => false,
  };
}

class ActionRunner {
  ActionRunner(this.client, {required this.readOnly, this.navigate})
    : _selection = client.selection,
      feedback = ActionFeedback(client.store, client.refreshEntity);
  final int _selection;
  bool _active = true;
  bool get active => _active && client.selection == _selection;
  void retire() {
    _active = false;
    feedback.clear();
  }

  final void Function(String)? navigate;

  final HaClient client;
  final bool readOnly;
  final ActionFeedback feedback;

  bool canAct(CardSpec card, double width) =>
      active &&
      !readOnly &&
      !card.readOnly &&
      client.canWrite &&
      client.registry.visible(card.id) &&
      client.store[card.id] != null &&
      card.visible(VisibilityRules(client.store, client.userId, width));

  (String, String, Json, bool) _configured(CardSpec card, Json action) {
    final target = action['target'] as Json?;
    final data = (action['data'] ?? action['service_data']) as Json?;
    final String name = action['perform_action'] ?? action['service'];
    final service = name.split('.').last;
    final targetIds = target?['entity_id'];
    final targetId = targetIds is List && targetIds.length == 1
        ? targetIds.single
        : targetIds;
    final direct =
        targetId is String &&
        target!.length == 1 &&
        data?['entity_id'] == null &&
        name.startsWith('${domainOf(targetId)}.');
    final payload = data ?? const <String, dynamic>{};
    final entity = client.store[card.id];
    final predictable =
        direct &&
        targetId == card.id &&
        entity != null &&
        allowedService(card.id, entity, service, payload);
    return (name, service, payload, predictable);
  }

  bool blocked(CardSpec card, Json action) {
    switch (action['action']) {
      case 'toggle':
        return feedback.blocked(card.id, 'toggle');
      case 'perform-action' || 'call-service':
        final (name, service, payload, predictable) = _configured(card, action);
        return feedback.blocked(
          card.feedbackId,
          predictable ? service : name,
          payload,
        );
      default:
        return false;
    }
  }

  Future<void> perform(
    CardSpec card,
    double width,
    Json action, {
    required bool confirmed,
  }) async {
    if (!active ||
        readOnly ||
        card.readOnly ||
        !client.canWrite ||
        !card.visible(VisibilityRules(client.store, client.userId, width)) ||
        (card.id.isNotEmpty && !canAct(card, width)) ||
        !validAction(action) ||
        !['perform-action', 'call-service'].contains(action['action']) ||
        (action['confirmation'] != null &&
            action['confirmation'] != false &&
            !confirmed)) {
      throw const HaFailure('Action unavailable.');
    }
    final target = action['target'] as Json?;
    final data = (action['data'] ?? action['service_data']) as Json?;
    final ids = [target?['entity_id'], data?['entity_id']];
    for (final value in ids.whereType<Object>()) {
      for (final id in value is List ? value : [value]) {
        if (id is! String ||
            client.store[id] == null ||
            !client.registry.visible(id)) {
          throw const HaFailure('Target unavailable.');
        }
      }
    }
    final (name, service, payload, predictable) = _configured(card, action);
    await feedback.send(
      card.feedbackId,
      predictable ? service : name,
      payload,
      () {
        if (predictable &&
            (!canAct(card, width) ||
                !allowedService(
                  card.id,
                  client.store[card.id]!,
                  service,
                  payload,
                ))) {
          throw const HaFailure('Action unavailable.');
        }
        return client.perform(name, target, data);
      },
      predict: predictable,
    );
  }

  Future<void> run(
    CardSpec card,
    double width,
    String service, {
    Json data = const {},
    bool confirmed = false,
  }) async {
    final id = card.id;
    bool valid() =>
        canAct(card, width) &&
        allowedService(id, client.store[id]!, service, data);
    if (!valid() ||
        (service != 'toggle' &&
            const [
              'button',
              'input_button',
              'scene',
              'script',
              'lock',
            ].contains(domainOf(id)) &&
            !confirmed)) {
      throw const HaFailure('Action unavailable.');
    }
    await feedback.send(id, service, data, () {
      // A newer target may have waited for an earlier write to complete.
      if (!valid()) throw const HaFailure('Action unavailable.');
      return client.call(id, service, data);
    });
  }
}
