import 'package:material_ui/material_ui.dart';

import '../core/client/ha_client.dart';
import '../core/models/entity.dart';
import '../lovelace/card_normalizer.dart';
import '../lovelace/entity_presenter.dart';
import 'icons/mdi.dart';

class WeatherCard extends StatefulWidget {
  const WeatherCard({super.key, required this.client, required this.presenter});
  final HaClient client;
  final EntityPresenter presenter;

  String? get forecastType {
    if (client.closed ||
        presenter.options['show_forecast'] == false ||
        presenter.state == 'unavailable') {
      return null;
    }
    return label(presenter.options['forecast_type'], 'daily');
  }

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  EntityPresenter get p => widget.presenter;
  List<Json>? forecast;
  VoidCallback? stop;

  @override
  void initState() {
    super.initState();
    watch();
  }

  @override
  void didUpdateWidget(WeatherCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.presenter.id != p.id ||
        oldWidget.forecastType != widget.forecastType) {
      stop?.call();
      watch();
    }
  }

  void watch() {
    forecast = null;
    final type = widget.forecastType;
    stop = type == null
        ? null
        : widget.client.watchForecast(p.id, type, (rows) {
            setState(
              () => forecast = rows
                  .where(
                    (row) =>
                        row['temperature'] is num &&
                        DateTime.tryParse(label(row['datetime'])) != null,
                  )
                  .take(5)
                  .toList(),
            );
          });
  }

  @override
  void dispose() {
    stop?.call();
    super.dispose();
  }

  String temperature(dynamic n, {bool unit = false}) {
    if (n is! num || !n.isFinite) return '–';
    final value = p.options['round_temperature'] == true || n == n.truncate()
        ? n.round()
        : n;
    return '$value${unit ? label(p.attrs["temperature_unit"], "°") : "°"}';
  }

  String period(Json row) {
    final date = DateTime.parse(row['datetime']).toLocal();
    if (widget.forecastType == 'hourly') {
      return '${date.hour.toString().padLeft(2, "0")}:${date.minute.toString().padLeft(2, "0")}';
    }
    final day = const [
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ][date.weekday - 1];
    if (widget.forecastType == 'twice_daily') {
      return '$day\n${row["is_daytime"] == false ? "Night" : "Day"}';
    }
    return DateUtils.isSameDay(date, DateTime.now()) ? 'Today' : day;
  }

  Widget current(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final attrs = p.attrs;
    final wind = attrs['wind_speed'];
    final value = attrs['humidity'];
    final secondary = label(p.options['secondary_info_attribute'], 'humidity');
    final first = forecast?.firstOrNull;
    final detail = switch (secondary) {
      'humidity' => value is num ? '$value%' : null,
      'extrema' =>
        first?['templow'] is num
            ? '${temperature(first?["temperature"])} / ${temperature(first?["templow"])}'
            : null,
      'precipitation' =>
        first?['precipitation'] is num
            ? '${first?["precipitation"]} ${label(attrs["precipitation_unit"])}'
            : null,
      'wind_speed' => null,
      _ =>
        attrs[secondary] is num
            ? '${pretty(secondary)} ${attrs[secondary]} ${label(attrs["${secondary}_unit"])}'
            : null,
    };
    Widget metric(String icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(mdi[icon], size: 16, color: c.primary),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              color: c.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    final condition = p.state == 'partlycloudy'
        ? 'Partly cloudy'
        : pretty(p.state.replaceAll('-', ' '));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Sky(p.state, 53),
                const SizedBox(width: 10),
                Text(
                  temperature(attrs['temperature'], unit: true),
                  style: theme.textTheme.headlineLarge?.copyWith(
                    fontSize: 36,
                    letterSpacing: -1.5,
                  ),
                ),
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(condition, style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Wrap(
                spacing: 11,
                children: [
                  if (detail != null)
                    metric(
                      secondary == 'humidity'
                          ? 'water-outline'
                          : secondary == 'precipitation'
                          ? 'weather-rainy'
                          : 'thermometer',
                      detail,
                    ),
                  if (wind is num)
                    metric(
                      'weather-windy',
                      '$wind ${label(attrs["wind_speed_unit"])}'.trim(),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget outlook(BuildContext context) {
    final theme = Theme.of(context);
    final rows = forecast;
    if (rows == null || rows.isEmpty) {
      return Center(
        child: Text(
          rows == null ? 'Loading forecast…' : 'Forecast unavailable',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return LayoutBuilder(
      builder: (_, box) {
        final count =
            (box.maxWidth / MediaQuery.textScalerOf(context).scale(52))
                .floor()
                .clamp(1, rows.length);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in rows.take(count))
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      period(row),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 5),
                    _Sky(label(row['condition']), 26),
                    const SizedBox(height: 5),
                    Text(
                      temperature(row['temperature']),
                      style: theme.textTheme.titleMedium,
                    ),
                    if (row['templow'] is num)
                      Text(
                        temperature(row['templow']),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final showCurrent = p.options['show_current'] != false;
    final name = label(p.options['name']);
    if (!showCurrent && p.options['show_forecast'] == false) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 6),
              child: Text(name, style: Theme.of(context).textTheme.titleSmall),
            ),
          if (p.state == 'unavailable')
            Text('${name.isEmpty ? p.name : "Weather"} unavailable')
          else ...[
            if (showCurrent) current(context),
            if (widget.forecastType != null) ...[
              if (showCurrent)
                const Divider(height: 21, indent: 5, endIndent: 5),
              outlook(context),
            ],
          ],
        ],
      ),
    );
  }
}

class _Sky extends StatelessWidget {
  const _Sky(this.kind, this.size);
  final String kind;
  final double size;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final sun = dark ? const Color(0xffffcc65) : const Color(0xffe99409);
    final cloud = dark ? const Color(0xffb5cfe3) : const Color(0xff708eaa);
    final blue = dark ? const Color(0xff7ac7ff) : const Color(0xff2e7fb8);
    if (kind == 'partlycloudy') {
      return Semantics(
        label: 'Partly cloudy',
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                right: 0,
                child: Icon(mdi['weather-sunny'], size: size * .72, color: sun),
              ),
              Positioned(
                bottom: -size * .03,
                left: 0,
                child: Icon(
                  mdi['cloud'],
                  size: size * .84,
                  color: colors.surfaceContainerLow,
                ),
              ),
              Positioned(
                bottom: -size * .01,
                left: 0,
                child: Icon(mdi['cloud'], size: size * .78, color: cloud),
              ),
            ],
          ),
        ),
      );
    }
    final icon = switch (kind) {
      'clear-night' => 'weather-night',
      'exceptional' => 'alert-outline',
      _ => 'weather-$kind',
    };
    return Icon(
      mdi[icon] ?? mdi['help-circle-outline'],
      semanticLabel: kind.replaceAll('-', ' '),
      size: size,
      color: switch (kind) {
        'sunny' || 'lightning' || 'exceptional' => sun,
        'rainy' || 'pouring' || 'lightning-rainy' || 'snowy-rainy' => blue,
        _ => cloud,
      },
    );
  }
}
