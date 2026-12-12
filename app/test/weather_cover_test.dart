import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/card_normalizer.dart';
import 'package:dashboard_companion/ui/cover_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'auto_entities_test.dart' show dashboard;
import 'home_test.dart' show TestClient;
import 'lovelace_test.dart' show mount, state;

const weather = {'type': 'weather-forecast', 'entity': 'weather.home'};
const blind = {
  'type': 'tile',
  'entity': 'cover.blind',
  'features': [
    {'type': 'cover-position'},
    {'type': 'cover-open-close'},
  ],
};

class _Client extends TestClient {
  final sent = <(String, Json)>[];
  final watched = <String>[];
  void Function(List<Json>)? update;
  _Client() {
    store.apply({
      'a': {
        'weather.home': state('partlycloudy', 'Home', {
          'temperature': 18.3,
          'temperature_unit': '°C',
          'humidity': 64,
          'wind_speed': 12,
          'wind_speed_unit': 'km/h',
        }),
        'cover.blind': state('open', 'Living room', {
          'current_position': 50,
          'supported_features': 15,
        }),
        'cover.kitchen': state('closing', 'Kitchen', {
          'current_position': 30,
          'supported_features': 15,
        }),
      },
    });
  }
  @override
  VoidCallback watchForecast(
    String id,
    String type,
    void Function(List<Json>) callback,
  ) {
    expect(id, 'weather.home');
    watched.add(type);
    update = callback;
    return () => update = null;
  }

  @override
  Future<void> call(String id, String service, Json data) async {
    expect(id, 'cover.blind');
    sent.add((service, data));
  }
}

void main() {
  late _Client client;
  setUp(() => client = _Client());
  tearDown(() => client.close());
  test('weather needs a weather entity and a supported forecast type', () {
    for (final card in [
      {...weather, 'entity': 'sensor.temp'},
      {...weather, 'forecast_type': 'other'},
    ]) {
      expect(
        CardNormalizer().normalize(card, 'card').support,
        Support.unsupported,
      );
    }
  });
  testWidgets(
    'forecast updates independently of current conditions, then unsubscribes',
    (t) async {
      await mount(t, client, dashboard(weather), size: const Size(360, 800));
      expect(client.watched, ['daily']);
      for (final text in ['18.3°C', 'Partly cloudy', '64%', '12 km/h']) {
        expect(find.text(text), findsOneWidget);
      }
      client.update!([
        {'datetime': 'invalid', 'temperature': 32},
        for (var i = 1; i <= 6; i++)
          {
            'datetime': '2026-01-0${i}T12:00:00',
            'temperature': 20 + i,
            'templow': i,
            'condition': 'rainy',
          },
      ]);
      await t.pump();
      expect(find.text('21°'), findsOneWidget);
      expect(find.text('5°'), findsOneWidget);
      expect(find.text('26°'), findsNothing);
      client.store.apply({
        'c': {
          'weather.home': {
            '+': {'s': 'sunny'},
          },
        },
      });
      await t.pump();
      expect(find.text('Sunny'), findsOneWidget);
      expect(client.watched, ['daily']);
      client.update!([]);
      await t.pump();
      expect(find.text('Forecast unavailable'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(client.update, isNull);
    },
  );
  testWidgets('current-only, rounding and unavailable states', (t) async {
    await mount(
      t,
      client,
      dashboard({
        ...weather,
        'show_forecast': false,
        'round_temperature': true,
        'name': 'Garden',
      }),
    );
    expect(find.text('18°C'), findsOneWidget);
    expect(find.text('Garden'), findsOneWidget);
    expect(client.watched, isEmpty);
    client.store.apply({
      'c': {
        'weather.home': {
          '+': {'s': 'unavailable'},
        },
      },
    });
    await t.pump();
    expect(find.text('18°C'), findsNothing);
    expect(find.text('Weather unavailable'), findsOneWidget);
  });
  for (final type in ['hourly', 'twice_daily']) {
    testWidgets('$type forecast-only card', (t) async {
      await mount(
        t,
        client,
        dashboard({
          ...weather,
          'show_current': false,
          'forecast_type': type,
          'round_temperature': true,
        }),
      );
      expect(client.watched, [type]);
      client.update!([
        {
          'datetime': '2026-01-01T04:30:00',
          'is_daytime': false,
          'temperature': -2.7,
        },
      ]);
      await t.pump();
      expect(find.text('18°C'), findsNothing);
      expect(find.text('-3°'), findsOneWidget);
      expect(
        find.text(type == 'hourly' ? '04:30' : 'Thu\nNight'),
        findsOneWidget,
      );
    });
  }
  testWidgets(
    'compact paired controls stay distinct and send only supported actions',
    (t) async {
      await mount(
        t,
        client,
        dashboard({
          'type': 'horizontal-stack',
          'cards': [
            blind,
            {...blind, 'entity': 'cover.kitchen'},
          ],
        }),
        size: const Size(360, 800),
      );
      expect(find.byType(Slider), findsNothing);
      expect(
        t.getSize(find.byType(CoverTile).first).height,
        lessThanOrEqualTo(96),
      );
      expect(find.text('Closing · 30%'), findsOneWidget);
      for (final action in ['Open', 'Stop', 'Close']) {
        expect(find.byTooltip('$action cover'), findsNWidgets(2));
        await t.tap(find.byTooltip('$action cover').first);
        await t.pump();
      }
      expect(client.sent.map((v) => v.$1), [
        'open_cover',
        'stop_cover',
        'close_cover',
      ]);
      client.store.apply({
        'c': {
          'cover.blind': {
            '+': {
              'a': {'current_position': 100, 'supported_features': 5},
            },
          },
        },
      });
      await t.pump();
      expect(find.text('Fully open'), findsOneWidget);
      expect(find.byTooltip('Close cover'), findsOneWidget);
      expect(find.byTooltip('Stop cover'), findsOneWidget);
      await t.tap(find.byTooltip('Open cover').first);
      expect(client.sent, hasLength(3));
    },
  );
  testWidgets('drag up to open, down to close, send only on release', (
    t,
  ) async {
    await mount(t, client, dashboard(blind));
    final center = t.getCenter(find.bySemanticsLabel('Living room position'));
    for (final dy in [-1.0, 1.0]) {
      final gesture = await t.startGesture(center);
      await gesture.moveBy(Offset(0, dy * 22));
      await t.pump();
      await gesture.moveBy(Offset(0, dy * 12));
      await t.pump();
      expect(find.text(dy < 0 ? 'Fully open' : 'Closed'), findsOneWidget);
      expect(client.sent, isEmpty);
      await gesture.up();
      await t.pump();
      expect(client.sent.single.$1, 'set_cover_position');
      expect(client.sent.single.$2, {'position': dy < 0 ? 100 : 0});
      client.sent.clear();
    }
    final gesture = await t.startGesture(center);
    await gesture.moveBy(const Offset(0, 25));
    await t.pump();
    await gesture.cancel();
    await t.pump();
    expect(client.sent, isEmpty);
    expect(find.text('50% open'), findsOneWidget);
  });
  testWidgets('read-only cover has no service controls', (t) async {
    await mount(t, client, dashboard({...blind, 'read_only': true}));
    expect(find.byTooltip('Open cover'), findsNothing);
    expect(find.bySemanticsLabel('Living room position'), findsNothing);
    expect(find.text('50% open'), findsOneWidget);
  });
}
