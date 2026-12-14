import '../core/models/entity.dart';

const _modes = {'off', 'auto', 'heat', 'cool', 'heat_cool', 'dry', 'fan_only'};

// Some integrations report a humidity percentage as a numeric string.
num? climateReading(dynamic raw) {
  final value = raw is String ? num.tryParse(raw) : raw;
  return value is num && value.isFinite ? value : null;
}

List<String> hvacModes(Entity entity) {
  final modes = entity.attributes['hvac_modes'];
  if (modes is! List || !_modes.contains(entity.state)) return const [];
  return modes.whereType<String>().where(_modes.contains).toSet().toList();
}

// Home Assistant ClimateEntityFeature flags.
bool hasClimateFeature(Entity entity, int mask) {
  final flags = entity.attributes['supported_features'];
  return flags is int && flags >= 0 && flags & mask == mask;
}

class ClimateTarget {
  const ClimateTarget._(
    this.field,
    this.current,
    this.min,
    this.max,
    this.step,
  );

  final String field;
  final num current, min, max, step;
  String get service => 'set_$field';

  static ClimateTarget? from(String domain, Entity entity) {
    final humidity = domain == 'humidifier';
    if (humidity
        ? !const {'on', 'off'}.contains(entity.state)
        : domain != 'climate' ||
              !_modes.contains(entity.state) ||
              !hasClimateFeature(entity, 1)) {
      return null;
    }
    final attrs = entity.attributes;
    final field = humidity ? 'humidity' : 'temperature';
    final suffix = humidity ? 'humidity' : 'temp';
    final current = climateReading(attrs[field]);
    final min = attrs['min_$suffix'];
    final max = attrs['max_$suffix'];
    final step =
        attrs['target_${suffix}_step'] ??
        (humidity || attrs['temperature_unit'] == '°F' ? 1 : .5);
    if (current == null ||
        min is! num ||
        max is! num ||
        step is! num ||
        !min.isFinite ||
        !max.isFinite ||
        !step.isFinite ||
        min >= max ||
        current < min ||
        current > max ||
        step <= 0 ||
        step > max - min ||
        humidity &&
            (min < 0 || max > 100 || step % 1 != 0 || current % 1 != 0)) {
      return null;
    }
    return ClimateTarget._(field, current, min, max, step);
  }

  bool accepts(dynamic value) {
    if (value is! num ||
        !value.isFinite ||
        value < min ||
        value > max ||
        field == 'humidity' && value % 1 != 0) {
      return false;
    }
    final steps = (value - min) / step;
    return steps.isFinite && (steps - steps.roundToDouble()).abs() < 1e-6;
  }

  num rounded(num value) =>
      field == 'humidity' ? value.round() : num.parse(value.toStringAsFixed(6));
}
