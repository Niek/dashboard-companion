import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/auth/auth.dart';
import 'package:dashboard_companion/core/auth/vault.dart';
import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/state/session.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late AuthApi api;
  late Session session;
  late WebSocket socket;
  final requests = <Json>[];
  final events = <String, int>{};
  int attempts = 0, refreshes = 0;
  bool missing = false;
  bool adminOnly = false;
  String? deniedEvent;
  late Json dashboard;
  late String user;
  late bool dropCall, removed;
  Completer<int>? delayed;
  Completer<int>? templateStarted;
  Completer<int>? unsubscribed;
  void invalidate(String type) => socket.add(
    jsonEncode({
      'id': events[type],
      'type': 'event',
      'event': {'data': {}},
    }),
  );
  setUp(() async {
    requests.clear();
    events.clear();
    attempts = refreshes = 0;
    missing = false;
    adminOnly = false;
    deniedEvent = null;
    delayed = null;
    user = 'panel';
    dropCall = removed = false;
    dashboard = {
      'strategy': {'type': 'map'},
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = AuthApi('http://127.0.0.1:${server.port}', allowLocalHttp: true);
    session = Session(Credentials(api, 'manual'), false);
    server.listen((req) async {
      if (req.uri.path == '/auth/token') {
        refreshes++;
        await req.drain<void>();
        req.response.write(
          jsonEncode({'access_token': 'fresh', 'expires_in': 1800}),
        );
        await req.response.close();
        return;
      }
      final ws = socket = await WebSocketTransformer.upgrade(req);
      ws.add(jsonEncode({'type': 'auth_required'}));
      await for (final frame in ws) {
        final c = jsonDecode(frame as String) as Json;
        if (c['type'] == 'auth') {
          attempts++;
          ws.add(
            jsonEncode({
              'type': c['access_token'] == 'expired'
                  ? 'auth_invalid'
                  : 'auth_ok',
              'ha_version': 'mock',
            }),
          );
          continue;
        }
        requests.add(c);
        final id = c['id'];
        dynamic result;
        switch (c['type']) {
          case 'auth/current_user':
            result = {'id': user, 'is_admin': false};
          case 'get_config':
            result = {'recovery_mode': false};
          case 'get_panels':
            result = {
              'home': {'url_path': 'home', 'component_name': 'home'},
              'lovelace': {
                'url_path': 'lovelace',
                'require_admin': adminOnly,
                'component_name': 'lovelace',
              },
            };
          case 'lovelace/config':
            if (delayed != null && !delayed!.isCompleted) {
              delayed!.complete(id);
              continue;
            }
            result = dashboard;
          case 'render_template':
            templateStarted!.complete(id);
            continue;
          case 'unsubscribe_events':
            unsubscribed!.complete(c['subscription']);
          case 'call_service':
            if (dropCall) {
              await ws.close();
              return;
            }
          case 'config/entity_registry/list_for_display':
            result = {'entities': []};
          case 'config/area_registry/list':
            result = [
              {'area_id': 'kitchen', 'name': 'Kitchen'},
            ];
          case 'subscribe_events':
            events[c['event_type']] = id;
        }
        ws.add(
          jsonEncode([
            {
              'type': 'result',
              'id': id,
              'success':
                  !(missing && c['type'] == 'lovelace/config') &&
                  !(deniedEvent != null && c['event_type'] == deniedEvent),
              'result': result,
            },
            if (c['type'] == 'subscribe_entities')
              {
                'type': 'event',
                'id': id,
                'event': {
                  'a': {
                    if (!removed) 'light.desk': {'s': 'on', 'c': 'x', 'lc': 1},
                    if (removed) 'light.new': {'s': 'off', 'c': 'x', 'lc': 2},
                  },
                },
              },
          ]),
        );
      }
    });
  });
  tearDown(() async {
    session.close();
    api.close();
    await server.close(force: true);
  });
  test('non-admin guarded service targets, scoped invalidation and no stale writes', () async {
    await session.connect();
    final client = session.client;
    final runner = ActionRunner(client, readOnly: false);
    final card = CardSpec('light.desk');
    await runner.run(card, 480, 'toggle');
    final call = requests.singleWhere((c) => c['type'] == 'call_service');
    expect(call['target'], {'entity_id': card.id});
    expect(call['domain'], 'light');
    expect(call['service'], 'toggle');
    for (final spec in [
      CardSpec(card.id, inheritedReadOnly: true),
      CardSpec(card.id, options: {'type': 'custom:test'}),
      CardSpec(
        card.id,
        options: {
          'visibility': [
            {
              'condition': 'user',
              'users': ['different'],
            },
          ],
        },
      ),
    ]) {
      await expectLater(
        runner.run(spec, 480, 'toggle'),
        throwsA(isA<HaFailure>()),
      );
    }
    final ready = Completer<void>();
    client.onRegistry = ready.complete;
    for (var i = 0; i < 6; i++) {
      invalidate('area_registry_updated');
    }
    await ready.future.timeout(const Duration(seconds: 2));
    expect(
      requests.where((c) => c['type'] == 'config/area_registry/list'),
      hasLength(2),
    );
    expect(
      requests.where(
        (c) => c['type'] == 'config/entity_registry/list_for_display',
      ),
      hasLength(1),
    );
    final changed = Completer<void>();
    client.onInvalidated = changed.complete;
    invalidate('panels_updated');
    await changed.future.timeout(const Duration(seconds: 2));
    expect(client.canWrite, isFalse);
    await expectLater(
      runner.run(card, 480, 'toggle'),
      throwsA(isA<HaFailure>()),
    );
    expect(requests.where((c) => c['type'] == 'call_service'), hasLength(1));
  });
  test('read-only blocks writes even at the transport', () async {
    session = Session(Credentials(api, 'manual'), true);
    await session.connect();
    await expectLater(
      session.client.call('light.desk', 'toggle', {}),
      throwsA(isA<HaFailure>()),
    );
    expect(requests.where((c) => c['type'] == 'call_service'), isEmpty);
  });
  test('account mismatch closes and never publishes to UI', () async {
    await expectLater(
      session.connect(expectedUser: 'former'),
      throwsA(isA<HaFailure>()),
    );
    expect(session.client.closed, isTrue);
    expect(session.client.canWrite, isFalse);
  });
  for (final scenario in ['deleted', 'map', 'missing config']) {
    test('$scenario keeps the requested path and disables controls', () async {
      missing = scenario == 'missing config';
      final path = scenario == 'deleted' ? 'old-dashboard' : 'lovelace';
      await session.connect(path: path);
      expect(session.dashboard.path, path);
      expect(session.dashboard.nativeHome, isFalse);
      expect(session.client.canWrite, isFalse);
      expect(
        requests.where((c) => c['type'] == 'get_panels'),
        hasLength(scenario == 'map' ? 1 : 2),
      );
    });
  }
  test(
    'OAuth rejection retries once with a fresh connection, LLAT does not retry',
    () async {
      session = Session(
        Credentials.oauth(api, {
          'access_token': 'expired',
          'refresh_token': 'refresh',
          'expires_in': 1800,
        }),
        false,
      );
      await session.connect();
      expect(attempts, 2);
      expect(refreshes, 1);
      expect(
        requests.where((c) => c['type'] == 'subscribe_entities'),
        hasLength(1),
      );
      session.close();
      session = Session(Credentials(api, 'expired'), false);
      await expectLater(session.connect(), throwsA(isA<LoginRejected>()));
      expect(attempts, 3);
      expect(refreshes, 1);
    },
  );
  test(
    'secure account restore keeps origin and scope, logout clears them',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final vault = Vault();
      await vault.save(
        Account(
          Credentials.oauth(api, {
            'access_token': 'temporary',
            'refresh_token': 'refresh',
            'expires_in': 1800,
          }),
          'panel',
          'home',
          true,
        ),
      );
      final account = (await vault.read())!;
      expect(account.credentials.api.origin, api.origin);
      expect(account.credentials.secret, 'refresh');
      expect(account.credentials.refreshable, isTrue);
      expect(account.user, 'panel');
      expect(account.readOnly, isTrue);
      expect(await account.credentials.access(), 'fresh');
      account.credentials.api.close();
      await vault.clear();
      expect(await vault.read(), isNull);
    },
  );
  test('lost service response fails once, snapshot replacement is atomic and subscriptions unique', () async {
    dashboard = {
      'views': [
        {'title': 'Desk'},
      ],
    };
    await session.connect(path: 'lovelace');
    final first = session.client;
    final ready = Completer<void>();
    session.onChange = () {
      if (session.client != first && !ready.isCompleted) ready.complete();
    };
    var notified = 0;
    first.store.watch('light.desk', () {
      expect(first.store['light.desk'], isNull);
      expect(first.store['light.new']?.state, 'off');
      notified++;
    });
    dropCall = removed = true;
    await expectLater(
      first.call('light.desk', 'toggle', {}),
      throwsA(isA<HaFailure>()),
    );
    expect(first.canWrite, isFalse);
    await ready.future.timeout(const Duration(seconds: 5));
    expect(notified, 1);
    expect(session.client.canWrite, isTrue);
    expect(session.dashboard.path, 'lovelace');
    expect(requests.where((c) => c['type'] == 'call_service'), hasLength(1));
    expect(
      requests.where((c) => c['type'] == 'subscribe_entities'),
      hasLength(2),
    );
    for (final type in events.keys) {
      expect(requests.where((c) => c['event_type'] == type), hasLength(2));
    }
  });

  test(
    'access and config updates revalidate once on the same connection',
    () async {
      dashboard = {
        'views': [
          {'title': 'Old'},
        ],
      };
      await session.connect(path: 'lovelace');
      final ready = Completer<void>();
      session.onChange = () {
        if (!session.client.switching && !ready.isCompleted) ready.complete();
      };
      dashboard = {
        'views': [
          {'title': 'New'},
        ],
      };
      for (var i = 0; i < 4; i++) {
        invalidate('lovelace_updated');
      }
      await ready.future.timeout(const Duration(seconds: 3));
      expect(session.dashboard.config, dashboard);
      expect(
        requests.where((c) => c['type'] == 'lovelace/config'),
        hasLength(2),
      );
      expect(
        requests.where((c) => c['type'] == 'subscribe_entities'),
        hasLength(1),
      );
      missing = true;
      await session.select('lovelace');
      expect(session.dashboard.component, 'unavailable');
      expect(session.client.canWrite, isFalse);
    },
  );

  test(
    'restoring Lovelace overlaps config and feed, skipping unused defaults',
    () async {
      final ready = Completer<void>();
      session.onChange = () => ready.complete();
      dashboard = {
        'views': [{}],
      };
      session.restore(
        'lovelace',
        'panel',
        Dashboard('lovelace', 'cached', dashboard),
      );
      await ready.future.timeout(const Duration(seconds: 2));
      final types = requests.map((r) => r['type']).toList();
      expect(types, isNot(contains('lovelace/dashboards/list')));
      expect(types, isNot(contains('frontend/get_user_data')));
      expect(types, isNot(contains('frontend/get_system_data')));
      expect(
        types.indexOf('lovelace/config'),
        lessThan(types.indexOf('subscribe_entities')),
      );
      expect(types.where((t) => t == 'lovelace/config'), hasLength(1));
      expect(session.dashboard.component, 'lovelace');
    },
  );

  test(
    'returning to a dashboard reuses it but explicit refresh reloads it',
    () async {
      dashboard = {
        'views': [{}],
      };
      await session.connect(path: 'lovelace');
      final original = session.dashboard;
      await session.select('home');
      requests.clear();
      await session.select('lovelace');
      expect(session.dashboard, same(original));
      expect(requests, isEmpty);
      expect(session.client.canWrite, isTrue);
      dashboard = {
        'views': [
          {'title': 'Updated'},
        ],
      };
      await session.select('lovelace');
      expect(session.dashboard.config, dashboard);
      expect(requests.map((r) => r['type']), ['lovelace/config', 'get_panels']);
    },
  );

  test('an off-screen update evicts only that dashboard', () async {
    dashboard = {
      'views': [{}],
    };
    await session.connect(path: 'lovelace');
    await session.select('home');
    final home = session.dashboard;
    dashboard = {
      'views': [
        {'title': 'Updated'},
      ],
    };
    socket.add(
      jsonEncode({
        'id': events['lovelace_updated'],
        'type': 'event',
        'event': {
          'data': {'url_path': null},
        },
      }),
    );
    // A reply on the same connection fences the event.
    await session.client.load('lovelace');
    expect(session.client.needsReload, isFalse);
    await session.select('lovelace');
    expect(session.dashboard.config, dashboard);
    requests.clear();
    await session.select('home');
    expect(session.dashboard, same(home));
    expect(requests, isEmpty);
  });

  for (final event in ['lovelace_updated', 'panels_updated']) {
    test('denied $event subscription prevents reuse', () async {
      deniedEvent = event;
      dashboard = {
        'views': [{}],
      };
      await session.connect(path: 'lovelace');
      await session.select('home');
      missing = true;
      await session.select('lovelace');
      expect(session.dashboard.component, 'unavailable');
      expect(session.client.canWrite, isFalse);
    });
  }

  test('panel revocation discards a cached and a speculative config', () async {
    dashboard = {
      'views': [{}],
    };
    await session.connect(path: 'lovelace');
    await session.select('home');
    adminOnly = true;
    final changed = Completer<void>();
    session.client.onInvalidated = changed.complete;
    invalidate('panels_updated');
    await changed.future.timeout(const Duration(seconds: 2));
    await session.select('lovelace');
    expect(session.dashboard.component, 'unavailable');
    expect(session.dashboard.config, isNull);
    expect(session.client.canWrite, isFalse);
  });

  test('obsolete cache hit cannot publish over a second selection', () async {
    dashboard = {
      'views': [{}],
    };
    await session.connect(path: 'lovelace');
    await session.select('home');
    final changes = <String>[];
    session.onChange = () => changes.add(session.dashboard.path);
    await Future.wait([session.select('lovelace'), session.select('home')]);
    expect(changes, ['home']);
  });

  test('late config cannot overwrite a more recent selection', () async {
    await session.connect();
    delayed = Completer<int>();
    final loading = session.select('lovelace');
    final id = await delayed!.future;
    expect(session.client.canWrite, isFalse);
    await session.select('home');
    socket.add(
      jsonEncode({
        'id': id,
        'type': 'result',
        'success': true,
        'result': {
          'views': [{}],
        },
      }),
    );
    await loading;
    expect(session.dashboard.path, 'home');
    expect(session.client.canWrite, isTrue);
  });

  test(
    'different identity ends recovery without publishing a new feed',
    () async {
      await session.connect();
      final old = session.client;
      final ended = Completer<HaFailure>();
      session.onEnded = ended.complete;
      session.onChange = () {};
      old.close();
      user = 'another';
      removed = true;
      await session.select('home');
      expect(await ended.future, isA<AccountChanged>());
      expect(session.client, same(old));
      expect(old.store['light.new'], isNull);
      expect(old.canWrite, isFalse);
    },
  );

  test('logout cancels an outstanding dashboard switch', () async {
    await session.connect();
    delayed = Completer<int>();
    final loading = session.select('lovelace');
    await delayed!.future;
    session.close();
    await loading;
    expect(session.dashboard.path, 'home');
    expect(session.client.closed, isTrue);
  });

  test('configured service payload goes through unchanged and only after confirmation', () async {
    dashboard = {
      'views': [
        {'cards': []},
      ],
    };
    await session.connect(path: 'lovelace');
    final runner = ActionRunner(session.client, readOnly: false);
    final spec = CardSpec('', options: {'type': 'button'});
    final action = <String, dynamic>{
      'action': 'perform-action',
      'perform_action': 'light.turn_on',
      'target': {
        'entity_id': ['light.desk'],
      },
      'data': {'brightness': 90},
      'confirmation': true,
    };
    await expectLater(
      runner.perform(spec, 480, action, confirmed: false),
      throwsA(isA<HaFailure>()),
    );
    await runner.perform(spec, 480, action, confirmed: true);
    final sent = requests.singleWhere((c) => c['type'] == 'call_service');
    expect(sent['domain'], 'light');
    expect(sent['service'], 'turn_on');
    expect(sent['target'], action['target']);
    expect(sent['service_data'], action['data']);
  });
  for (final early in [true, false]) {
    test(
      'template events stop and unsubscribe exactly once, early disposal $early',
      () async {
        templateStarted = Completer<int>();
        unsubscribed = Completer<int>();
        await session.connect();
        final values = <String?>[];
        final rendered = Completer<void>();
        final stop = session.client.watchTemplate('{{ 1 }}', (value) {
          values.add(value);
          if (!rendered.isCompleted) rendered.complete();
        });
        final id = await templateStarted!.future;
        if (early) stop();
        socket.add(
          jsonEncode([
            {'id': id, 'type': 'result', 'success': true},
            {
              'id': id,
              'type': 'event',
              'event': {'result': '## One'},
            },
          ]),
        );
        if (!early) await rendered.future.timeout(const Duration(seconds: 2));
        stop();
        stop();
        expect(
          await unsubscribed!.future.timeout(const Duration(seconds: 2)),
          id,
        );
        expect(values, early ? [] : ['## One']);
        expect(
          requests.where((c) => c['type'] == 'unsubscribe_events'),
          hasLength(1),
        );
      },
    );
  }
}
