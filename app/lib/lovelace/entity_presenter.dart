import 'package:material_ui/material_ui.dart';

import '../core/models/entity.dart';
import '../state/registry_store.dart';
import '../ui/icons/mdi.dart';
import 'auto_dashboard.dart';

String pretty(String text) => text.isEmpty
    ? text
    : text[0].toUpperCase() + text.substring(1).replaceAll('_', ' ');

class EntityPresenter {
  EntityPresenter(
    this.id,
    this.entity,
    this.registry, {
    this.options = const {},
  });
  final String id;
  final Entity entity;
  final RegistryStore registry;
  final Json options;
  Json get attrs => entity.attributes;
  String get state => entity.state;
  String get domain => domainOf(id);

  String get name {
    final device = registry.device(id);
    final model = [
      device?['name_by_user'] ?? device?['name'],
      registry.entities[id]?['en'],
    ].whereType<String>().join(' ').trim();
    return [
      options['name'],
      attrs['friendly_name'],
      model,
      id,
    ].whereType<String>().firstWhere((s) => s.isNotEmpty);
  }

  String get tileValue {
    final level = attrs['brightness'];
    if (domain == 'light' &&
        state == 'on' &&
        options['state_content'] == null &&
        level is num &&
        level > 0 &&
        level <= 255) {
      return '${(level * 100 / 255).round().clamp(1, 100)}%';
    }
    return value;
  }

  String get value {
    if (state == 'unavailable' || state == 'unknown') return pretty(state);
    final precision = registry.entities[id]?['dp'];
    final numeric = num.tryParse(state);
    final text = numeric == null
        ? pretty(state)
        : precision is int && precision >= 0 && precision <= 20
        ? numeric.toStringAsFixed(precision)
        : state;
    final unit = attrs['unit_of_measurement'];
    return unit == null ? text : '$text $unit';
  }

  bool get active => const [
    'on',
    'open',
    'playing',
    'heat',
    'cool',
    'heating',
    'cooling',
    'unlocked',
    'home',
  ].contains(state);

  // Lovelace stateActive also colours readings, including zero, and buttons
  // that have never been pressed. Keep switch values tied to active above.
  bool get colorActive {
    if (state == 'unavailable') return false;
    final domain = this.domain;
    if (state == 'unknown') {
      return const {
        'ai_task',
        'button',
        'conversation',
        'event',
        'image',
        'infrared',
        'input_button',
        'notify',
        'radio_frequency',
        'scene',
        'stt',
        'tag',
        'tts',
        'wake_word',
        'datetime',
      }.contains(domain);
    }
    if (domain == 'alert') return state != 'idle';
    if (state == 'off') return false;
    return switch (domain) {
      'alarm_control_panel' => state != 'disarmed',
      'cover' || 'valve' => state != 'closed',
      'device_tracker' || 'person' => state != 'not_home',
      'lawn_mower' ||
      'vacuum' => !const ['idle', 'docked', 'paused'].contains(state),
      'lock' => state != 'locked',
      'media_player' => state != 'standby',
      'plant' => state == 'problem',
      'group' => const [
        'on',
        'home',
        'open',
        'locked',
        'problem',
      ].contains(state),
      'timer' => state == 'active',
      'timer_list' => state != '0',
      'camera' => state == 'streaming' || state == 'recording',
      _ => true,
    };
  }

  Color color(ColorScheme colors) {
    if (!active) return colors.onSurfaceVariant;
    final dark = colors.brightness == Brightness.dark;
    return switch (domain) {
      'light' ||
      'switch' ||
      'binary_sensor' => dark ? Colors.amber.shade300 : Colors.amber.shade900,
      'climate' => state.startsWith('cool') ? Colors.blue : Colors.deepOrange,
      _ => colors.primary,
    };
  }

  IconData get icon {
    final override =
        options['icon'] ?? attrs['icon'] ?? registry.entities[id]?['ic'];
    final fallback = switch (domain) {
      'light' => active ? 'lightbulb' : 'lightbulb-outline',
      'input_boolean' ||
      'switch' => active ? 'toggle-switch' : 'toggle-switch-off-outline',
      'cover' => active ? 'window-shutter-open' : 'window-shutter',
      'climate' => 'thermostat',
      'fan' => 'fan',
      'media_player' => 'speaker',
      'camera' => 'cctv',
      'image' => 'image-outline',
      'scene' => 'palette',
      'script' => 'script-text',
      'button' || 'input_button' => 'gesture-tap-button',
      'lock' => state == 'locked' ? 'lock' : 'lock-open',
      'input_number' || 'number' => 'tune',
      'input_select' || 'select' => 'format-list-bulleted',
      _ => switch (attrs['device_class']) {
        'temperature' => 'thermometer',
        'humidity' => 'water-percent',
        'battery' => 'battery',
        'power' => 'flash',
        'motion' => 'motion-sensor',
        'door' => active ? 'door-open' : 'door-closed',
        'window' => active ? 'window-open' : 'window-closed',
        _ =>
          domain == 'binary_sensor'
              ? 'checkbox-marked-circle-outline'
              : 'eye-outline',
      },
    };
    final icon = override is String
        ? override.replaceFirst(RegExp('^mdi:'), '')
        : fallback;
    return mdi[icon] ?? mdi['help-circle-outline']!;
  }
}
