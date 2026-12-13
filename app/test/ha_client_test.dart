import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/client/endpoint.dart';
import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late String origin;
  late HaClient client;
  final frames = jsonDecode(
    File('test/fixtures/ha-2026.12.2.json').readAsStringSync(),
  ) as List;
  final commands = <Json>[];

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    client = HaClient();
    commands.clear();
  });
  tearDown(() async {
    client.close();
    await server.close(force: true);
  });
  void serve({
    String? preference = 'lovelace',
    bool reject = false,
    bool empty = false,
    void Function(HttpRequest)? image,
    void Function(Json)? onUnsubscribe,
  }) {
    server.listen((request) async {
      if (request.uri.path != '/api/websocket' && image != null) {
        image(request);
        await request.response.close();
        return;
      }
      expect(request.uri.path, '/api/websocket');
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode(frames.first));
      await for (final frame in socket) {
        final command = jsonDecode(frame as String) as Json;
        final id = command['id'];
        if (command['type'] == 'auth') {
          expect(command['access_token'], 'test-only');
          socket.add(jsonEncode(reject ? {'type': 'auth_invalid'} : frames[1]));
          continue;
        }
        commands.add(command);
        Json result(dynamic value) => {
          'type': 'result',
          'success': true,
          'id': id,
          'result': value,
        };
        switch (command['type']) {
          case 'unsubscribe_events':
            onUnsubscribe?.call(command);
            socket.add(jsonEncode(result(null)));
          case 'weather/subscribe_forecast':
            socket.add(
              jsonEncode([
                result(null),
                {
                  'type': 'event',
                  'id': id,
                  'event': {
                    'type': 'daily',
                    'forecast': [
                      {'temperature': 20},
                      null,
                    ],
                  },
                },
              ]),
            );
          case 'auth/sign_path':
            socket.add(
              jsonEncode(result({'path': '${command['path']}?authSig=short'})),
            );
          case 'media_source/resolve_media':
            socket.add(
              jsonEncode(result({'url': '/api/image/serve/photo/original'})),
            );
          case 'get_panels':
            socket.add(
              jsonEncode(
                result({
                  for (final path in ['home', 'lovelace', 'dashboard-demo'])
                    path: {
                      'url_path': path,
                      'component_name': path == 'home' ? 'home' : 'lovelace',
                    },
                }),
              ),
            );
          case 'frontend/get_user_data':
            socket.add(
              jsonEncode(
                result({
                  'value': {'default_panel': preference},
                }),
              ),
            );
          case 'frontend/get_system_data':
            socket.add(
              jsonEncode(
                result({
                  'value': {'default_panel': 'home'},
                }),
              ),
            );
          case 'subscribe_entities':
            socket.add(
              jsonEncode([
                result(null),
                if (!empty)
                  for (final frame in frames.getRange(3, 5))
                    {...frame as Json, 'id': id},
              ]),
            );
            if (empty) {
              await socket.close();
              return;
            }
          case 'lovelace/config':
            socket.add(jsonEncode(result({'views': []})));
          default:
            socket.add(jsonEncode({...frames.last as Json, 'id': id}));
        }
      }
    });
  }

  Future<Dashboard> login({String? selected}) => client.connect(
    origin,
    'test-only',
    allowLocalHttp: true,
    selected: selected,
  );

  test(
    'weather events use their own subscription and unsubscribe once',
    () async {
      final unsubscribed = Completer<Json>();
      serve(onUnsubscribe: unsubscribed.complete);
      await login();
      final ready = Completer<List<Json>>();
      final stop = client.watchForecast(
        'weather.home',
        'daily',
        ready.complete,
      );
      expect(await ready.future, [
        {'temperature': 20},
      ]);
      final command = commands.singleWhere(
        (c) => c['type'] == 'weather/subscribe_forecast',
      );
      expect(command['entity_id'], 'weather.home');
      expect(command['forecast_type'], 'daily');
      stop();
      stop();
      expect((await unsubscribed.future)['subscription'], command['id']);
    },
  );

  test(
    'images use the selected origin, signed paths and no bearer token',
    () async {
      final urls = <String>[];
      serve(
        image: (request) {
          expect(request.headers.value('authorization'), isNull);
          urls.add(request.uri.toString());
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add([1, 2, 3]);
        },
      );
      await login();
      client.registry.available = true;
      client.store.apply({
        'a': {
          'camera.door': {'s': 'idle', 'c': 'x', 'lc': 1},
        },
      });
      for (final source in [
        '/local/logo.png',
        'media-source://image_upload/photo',
        '/api/camera_proxy/camera.door',
        '$origin/api/camera_proxy/camera.door?token=short',
      ]) {
        expect(await client.loadImage(source), [1, 2, 3]);
        expect(client.canReuseImage(source), isTrue);
      }
      expect(urls, [
        '/local/logo.png',
        '/api/image/serve/photo/original?authSig=short',
        '/api/camera_proxy/camera.door?authSig=short',
        '/api/camera_proxy/camera.door?token=short',
      ]);
      expect(
        commands.where((c) => c['type'] == 'auth/sign_path'),
        hasLength(2),
      );
      expect(
        commands
            .where((c) => c['type'] == 'media_source/resolve_media')
            .single['media_content_id'],
        'media-source://image_upload/photo',
      );
      const proxy = '/api/camera_proxy/camera.door';
      client.registry.entities['camera.door'] = {'hb': true};
      expect(client.canReuseImage(proxy), isFalse);
      client.registry.entities.clear();
      client.store.apply({
        'r': ['camera.door'],
      });
      expect(client.canReuseImage(proxy), isFalse);
      client.close();
      expect(client.canReuseImage('/local/logo.png'), isFalse);
      await expectLater(
        client.loadImage('/local/logo.png'),
        throwsA(isA<HaFailure>()),
      );
    },
  );

  test(
    'images reject hidden proxies, foreign origins, redirects and non-images',
    () async {
      final requests = <String>[];
      serve(
        image: (request) {
          requests.add(request.uri.path);
          if (request.uri.path == '/local/redirect') {
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set('location', '/local/followed');
          } else {
            request.response.headers.contentType = ContentType.html;
            request.response.write('not an image');
          }
        },
      );
      await login();
      client.registry.available = true;
      client.registry.entities['camera.door'] = {'hb': true};
      client.store.apply({
        'a': {
          'camera.door': {'s': 'idle', 'c': 'x', 'lc': 1},
        },
      });
      for (final source in [
        'https://other.invalid/local/logo.png',
        '//other.invalid/local/logo.png',
        'file:///local/logo.png',
        '/api/camera_proxy/camera.door?token=short',
        '/api/camera_proxy/camera.missing',
        '/api/camera_proxy_stream/camera.door',
        '/local/../api/states',
        '/api/services',
        '/local/redirect',
        '/local/html',
      ]) {
        await expectLater(client.loadImage(source), throwsA(isA<HaFailure>()));
      }
      expect(requests, ['/local/redirect', '/local/html']);
      expect(commands.where((c) => c['type'] == 'auth/sign_path'), isEmpty);
    },
  );

  test(
    'coalesced ack, snapshot and diff, optional failures and default route',
    () async {
      serve();
      final result = await login();
      expect(result.path, 'lovelace');
      expect(client.store['sensor.sample']!.state, '21');
      expect(client.events, 2);
      expect(commands.last['type'], 'lovelace/config');
      expect(commands.last['url_path'], isNull);
      expect(
        commands
            .where((c) => c['type'] == 'subscribe_entities')
            .single
            .containsKey('entity_ids'),
        isFalse,
      );
      expect(
        commands.where((c) => c['type'] == 'subscribe_events'),
        hasLength(6),
      );
      expect(
        commands.map((c) => c['id']),
        List.generate(commands.length, (i) => i + 1),
      );
    },
  );
  test('built-in Home skips config, named Lovelace path preserved', () async {
    serve(preference: null);
    expect((await login()).component, 'home');
    expect(commands.any((c) => c['type'] == 'lovelace/config'), isFalse);
    await client.load('dashboard-demo');
    expect(commands.last['url_path'], 'dashboard-demo');
  });
  test('missing selection never falls through to Home', () async {
    serve();
    await expectLater(login(selected: 'missing'), throwsA(isA<HaFailure>()));
    expect(client.closed, isTrue);
  });
  for (final cancel in [false, true]) {
    test(
      'upgrade overlaps token refresh and closes without sending auth, cancel=$cancel',
      () async {
        final token = Completer<String>();
        final upgraded = Completer<void>();
        final done = Completer<void>();
        final sent = <dynamic>[];
        server.listen((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.add(jsonEncode(frames.first));
          upgraded.complete();
          await socket.forEach(sent.add);
          done.complete();
        });
        final opening = client.connect(
          origin,
          token.future,
          allowLocalHttp: true,
        );
        await upgraded.future.timeout(const Duration(seconds: 2));
        if (cancel) {
          client.close();
          token.complete('unused');
        } else {
          token.completeError(const LoginRejected());
        }
        await expectLater(
          opening,
          // The server can finish upgrading before the client reads the
          // headers. Cancelling during that interval aborts the HTTP request.
          throwsA(
            cancel
                ? anyOf(isA<HttpException>(), isA<HaFailure>())
                : isA<LoginRejected>(),
          ),
        );
        await done.future.timeout(const Duration(seconds: 2));
        expect(sent, isEmpty);
        expect(client.closed, isTrue);
      },
    );
  }

  test('invalid token stops before bootstrap', () async {
    serve(reject: true);
    await expectLater(login(), throwsA(isA<HaFailure>()));
    expect(commands, isEmpty);
  });
  test('lost connection after ack fails promptly', () async {
    serve(empty: true);
    await expectLater(
      login().timeout(const Duration(seconds: 2)),
      throwsA(isA<HaFailure>()),
    );
  });
  test(
    'local HTTP requires consent, rejects other origins and unsafe URL parts',
    () {
      expect(
        socketEndpoint('https://example.com:8123/').toString(),
        'wss://example.com:8123/api/websocket',
      );
      expect(() => socketEndpoint(origin), throwsFormatException);
      for (final bad in [
        'http://example.com',
        'http://8.8.8.8',
        'https://a:b@example.com',
        'https://example.com/?token=123',
        'https://example.com/#test',
        'https://example.com/wrong',
      ]) {
        expect(
          () => socketEndpoint(bad, allowLocalHttp: true),
          throwsFormatException,
        );
      }
    },
  );
  test('upgrade redirect is refused before authentication', () async {
    var hits = 0;
    server.listen((request) async {
      hits++;
      if (hits == 1) {
        await request.response.redirect(Uri.parse('$origin/other'));
      } else {
        await request.response.close();
      }
    });
    await expectLater(login(), throwsA(isA<WebSocketException>()));
    expect(hits, 1);
  });
}
