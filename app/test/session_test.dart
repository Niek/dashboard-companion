import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/auth/auth.dart';
import 'package:dashboard_companion/core/auth/local_route.dart';
import 'package:dashboard_companion/core/auth/vault.dart';
import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/action_runner.dart';
import 'package:dashboard_companion/state/session.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Alternate extends LocalRoute {
  _Alternate(String address, {this.home = true, this.pending})
    : super(address, 'https://example.org', 'id');

  final bool home;
  final Future<String?>? pending;
  @override
  Future<String?> probe() async =>
      pending ?? Future.value(home ? 'id' : 'different');
}

void main() {
  late HttpServer server;
  late AuthApi api;
  late Session session;
  late WebSocket socket;
  final requests = <Json>[];
  final events = <String, int>{};
  int attempts = 0, refreshes = 0;
  bool missing = false, ignorePing = false;
  bool adminOnly = false;
  String? deniedEvent;
  late Json dashboard;
  late String user;
  late bool dropCall, removed;
  Completer<int>? delayed;
  Completer<void>? areaRequest, areaResponse;
  Completer<void>? bothAuthenticating;
  Completer<void>? primaryClosed;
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
    missing = ignorePing = false;
    adminOnly = false;
    deniedEvent = null;
    delayed = null;
    unsubscribed = null;
    areaRequest = areaResponse = null;
    bothAuthenticating = null;
    primaryClosed = null;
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
        if (ignorePing && c['type'] == 'ping') continue;
        if (c['type'] == 'auth') {
          attempts++;
          if (c['access_token'] == 'expired' && primaryClosed != null) {
            primaryClosed!.complete(ws.done.then<void>((_) {}));
          }
          if (bothAuthenticating != null) {
            if (attempts == 2) bothAuthenticating!.complete();
            await bothAuthenticating!.future;
          }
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
            unsubscribed?.complete(c['subscription']);
          case 'call_service':
            if (dropCall) {
              await ws.close();
              return;
            }
          case 'config/entity_registry/list_for_display':
            result = {'entities': []};
          case 'config/area_registry/list':
            areaRequest?.complete();
            if (areaResponse != null) await areaResponse!.future;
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
  test('resume pings a healthy feed without resetting the dashboard', () async {
    await session.connect();
    final live = session.client;
    await Future.wait([session.resume(), session.resume()]);
    expect(requests.where((c) => c['type'] == 'ping'), hasLength(1));
    expect(session.client, same(live));
    expect(attempts, 1);
  });

  test(
    'wake bypasses backoff and replaces an offline feed just once',
    () async {
      session.onChange = () {};
      await session.connect();
      final old = session.client;
      old.close();
      removed = true;
      await Future.wait([session.resume(), session.resume()]);
      expect(session.client.closed, isFalse);
      expect(session.client, isNot(same(old)));
      expect(session.client.store['light.new'], isNotNull);
      expect(attempts, 2);
      expect(requests.where((c) => c['type'] == 'call_service'), isEmpty);
    },
  );

  test(
    'wake replaces a silent socket and never reconnects after logout',
    () async {
      session.onChange = () {};
      await session.connect();
      ignorePing = true;
      final old = session.client;
      await session.resume();
      expect(old.closed, isTrue);
      expect(session.client.closed, isFalse);
      session.close();
      await session.resume();
      expect(attempts, 2);
    },
  );

  test(
    'a verified endpoint opens the local feed and retains the primary URL',
    () async {
      final primary = AuthApi('https://127.0.0.1:${server.port}');
      addTearDown(primary.close);
      session = Session(
        Credentials(
          primary,
          'refresh',
          refreshable: true,
          local: _Alternate(api.origin),
        ),
        true,
      );
      await session.connect();
      expect(session.auth.api, same(primary));
      expect(refreshes, 1);
      expect(attempts, 1);
      expect(session.client.readOnly, isTrue);
    },
  );

  test(
    'an early primary rejection waits for a verified local connection',
    () async {
      primaryClosed = Completer<void>();
      final credentials = Credentials.oauth(api, {
        'access_token': 'expired',
        'refresh_token': 'refresh',
        'expires_in': 1800,
      });
      credentials.local = _Alternate(
        api.origin,
        pending: primaryClosed!.future.then((_) => 'id'),
      );
      session = Session(credentials, true);
      await session.connect().timeout(const Duration(seconds: 3));
      expect(attempts, 2);
      expect(refreshes, 1);
      expect(
        requests.where((c) => c['type'] == 'subscribe_entities'),
        hasLength(1),
      );
    },
  );

  test('both sockets can authenticate but only one starts a feed', () async {
    bothAuthenticating = Completer<void>();
    session = Session(
      Credentials(api, 'manual', local: _Alternate(api.origin)),
      false,
    );
    await session.connect().timeout(const Duration(seconds: 3));
    expect(attempts, 2);
    for (final type in [
      'auth/current_user',
      'get_config',
      'subscribe_entities',
    ]) {
      expect(requests.where((c) => c['type'] == type), hasLength(1));
    }
    await session.client.call('light.desk', 'toggle', {});
    expect(requests.where((c) => c['type'] == 'call_service'), hasLength(1));
  });

  test(
    'late LAN verification cannot delay HTTPS or reopen a session',
    () async {
      final pending = Completer<String?>();
      session = Session(
        Credentials(
          api,
          'manual',
          local: _Alternate(api.origin, pending: pending.future),
        ),
        true,
      );
      await session.connect().timeout(const Duration(seconds: 3));
      session.close();
      pending.complete('id');
      await pumpEventQueue();
      expect(attempts, 1);
      expect(session.client.closed, isTrue);
    },
  );

  for (final home in [true, false]) {
    test(
      'public wins against a hanging or unverified LAN (home=$home)',
      () async {
        final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => slow.close(force: true));
        var hits = 0;
        slow.listen((req) {
          hits++;
        });
        session = Session(
          Credentials(
            api,
            'refresh',
            refreshable: true,
            local: _Alternate('http://127.0.0.1:${slow.port}', home: home),
          ),
          true,
        );
        await session.connect().timeout(const Duration(seconds: 3));
        expect(hits, home ? greaterThan(0) : equals(0));
        expect(refreshes, 1);
        expect(attempts, 1);
      },
    );
  }

  test(
    'LAN closes before auth, primary succeeds without replaying commands',
    () async {
      final dropping = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => dropping.close(force: true));
      var hits = 0;
      dropping.listen((req) async {
        final ws = await WebSocketTransformer.upgrade(req);
        hits++;
        await ws.close();
      });
      session = Session(
        Credentials(
          api,
          'manual',
          local: _Alternate('http://127.0.0.1:${dropping.port}'),
        ),
        false,
      );
      await session.connect();
      expect(hits, 1);
      expect(attempts, 1);
      expect(requests.where((c) => c['type'] == 'call_service'), isEmpty);
    },
  );

  test('both routes reject a manual token without retrying', () async {
    session = Session(
      Credentials(api, 'expired', local: _Alternate(api.origin)),
      false,
    );
    await expectLater(session.connect(), throwsA(isA<LoginRejected>()));
    expect(attempts, 2);
  });

  test('reply without a change reads only the target and releases the temporary subscription', () async {
    await session.connect();
    final client = session.client;
    final runner = ActionRunner(client, readOnly: false);
    addTearDown(runner.retire);
    unsubscribed = Completer<int>();
    await runner.run(CardSpec('light.desk'), 480, 'toggle');
    final cancelled = await unsubscribed!.future.timeout(
      const Duration(seconds: 2),
    );
    final reads = requests
        .where((r) => r['type'] == 'subscribe_entities')
        .toList();
    expect(reads, hasLength(2));
    expect(reads.last['entity_ids'], ['light.desk']);
    expect(cancelled, reads.last['id']);
    expect(runner.feedback.blocked('light.desk', 'toggle'), isFalse);
    expect(client.store['light.desk']!.state, 'on');
    expect(requests.where((r) => r['type'] == 'call_service'), hasLength(1));
  });

  test(
    'a targeted snapshot updates only older data and preserves other entities',
    () async {
      await session.connect();
      final client = session.client;
      // The test server always sends light.desk=on at timestamp 1.
      for (final timestamp in [0, 2]) {
        client.store.apply({
          'a': {
            'light.desk': {'s': 'off', 'lc': timestamp, 'c': 'x'},
            'light.other': {'s': 'off', 'lc': 2, 'c': 'x'},
          },
        });
        await client.refreshEntity('light.desk');
        expect(
          client.store['light.desk']!.state,
          timestamp == 0 ? 'on' : 'off',
        );
        expect(client.store['light.other']!.state, 'off');
      }
    },
  );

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
    areaRequest = Completer<void>();
    areaResponse = Completer<void>();
    final pending = Completer<void>();
    client.onInvalidated = pending.complete;
    for (var i = 0; i < 6; i++) {
      invalidate('area_registry_updated');
    }
    await pending.future.timeout(const Duration(seconds: 2));
    expect(client.supportsControls, isTrue);
    expect(client.canWrite, isFalse);
    await expectLater(
      runner.run(card, 480, 'toggle'),
      throwsA(isA<HaFailure>()),
    );
    await areaRequest!.future.timeout(const Duration(seconds: 2));
    expect(client.registryPending, isTrue);
    expect(client.supportsControls, isTrue);
    expect(client.canWrite, isFalse);
    areaResponse!.complete();
    await ready.future.timeout(const Duration(seconds: 2));
    expect(client.canWrite, isTrue);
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
