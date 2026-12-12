import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../lovelace/areas_dashboard.dart';
import '../../state/entity_store.dart';
import '../../state/registry_store.dart';
import '../models/entity.dart';
import 'endpoint.dart';

class HaFailure implements Exception {
  const HaFailure(this.reason);
  final String reason;
}

class LoginRejected extends HaFailure {
  const LoginRejected() : super('Home Assistant rejected the login.');
}

class Dashboard {
  Dashboard(this.path, this.component, this.config);
  final String path;
  final String component;
  final Json? config;
  late final areas = component == 'lovelace'
      ? AreasDashboard.parse(config)
      : null;
  bool get supported => nativeHome || areas != null || hasViews;

  bool get hasViews =>
      component == 'lovelace' &&
      config?['strategy'] == null &&
      config?['views'] is List &&
      (config!['views'] as List).isNotEmpty &&
      (config!['views'] as List).every((v) => v is Json);

  bool get nativeHome {
    if (component == 'home') return true;
    final options = config;
    if (component != 'lovelace' ||
        options == null ||
        options.keys.any((key) => key != 'strategy' && key != 'title')) {
      return false;
    }
    final strategy = options['strategy'];
    return strategy is Map &&
        strategy.length == 1 &&
        const ['home', 'original-states'].contains(strategy['type']);
  }
}

/// One authenticated connection. Replacing a session also replaces its feed.
class HaClient {
  HaClient({this.readOnly = true});
  final bool readOnly;
  bool _usable = false;
  int _selection = 0;
  int get selection => _selection;
  bool switching = false;
  void Function()? onReload;
  void Function()? onDisconnect;
  EntityStore store = EntityStore();
  final _http = UpgradeClient();
  final _pending = <int, Completer<dynamic>>{};
  final _events = <int, void Function(Json)>{};
  final _ready = Completer<void>();
  final _snapshot = Completer<void>();
  bool get closed => _closed;
  final metadata = <String, dynamic>{};
  final invalidated = <String>{};
  static const _timeout = Duration(seconds: 15);
  WebSocket? _socket;
  Timer? _ping;
  int _sequence = 0;
  bool _closed = false;
  String version = '';
  int events = 0;
  Json panels = {};
  void Function()? onClosed;
  void Function()? onInvalidated;
  void Function()? onRegistry;
  RegistryStore registry = RegistryStore.from({});
  String? get userId => metadata['auth/current_user']?['id'] as String?;
  bool get registryPending => invalidated.any(registryCommands.containsKey);
  Timer? _debounce;
  bool _loading = true;
  String? _path;
  bool get needsReload =>
      invalidated.contains('panels_updated') ||
      invalidated.contains('lovelace_updated');
  bool get canWrite =>
      !readOnly &&
      _usable &&
      !switching &&
      !_closed &&
      !_loading &&
      !needsReload &&
      !registryPending &&
      userId != null &&
      registry.available &&
      metadata['get_config']?['recovery_mode'] == false;

  Future<void> call(String id, String service, Json data) async {
    if (!canWrite || store[id] == null || !registry.visible(id)) {
      throw const HaFailure('Controls unavailable.');
    }
    await _send(
      'call_service',
      args: {
        'domain': id.split('.').first,
        'service': service,
        'target': {'entity_id': id},
        'service_data': data,
      },
    );
  }

  Future<void> perform(String action, Json? target, Json? data) async {
    if (!canWrite) throw const HaFailure('Controls unavailable.');
    final parts = action.split('.');
    await _send(
      'call_service',
      args: {
        'domain': parts.first,
        'service': parts.last,
        'target': ?target,
        'service_data': ?data,
      },
    );
  }

  Future<Dashboard> connect(
    String server,
    String token, {
    bool allowLocalHttp = false,
    String? selected,
    bool recoverMissing = false,
  }) async {
    final uri = socketEndpoint(server, allowLocalHttp: allowLocalHttp);
    if (token.trim().isEmpty) throw const HaFailure('Enter an access token.');
    try {
      final socket = await WebSocket.connect(
        uri.toString(),
        customClient: _http,
      ).timeout(_timeout);
      if (_closed) {
        unawaited(socket.close());
        throw const HaFailure('Connection cancelled.');
      }
      _socket = socket;
      String? credential = token.trim();
      socket.listen(
        (frame) {
          try {
            final decoded = jsonDecode(frame as String);
            for (final Json message in decoded is List ? decoded : [decoded]) {
              if (_closed) break;
              if (!_ready.isCompleted) {
                if (message['type'] == 'auth_required' && credential != null) {
                  socket.add(
                    jsonEncode({'type': 'auth', 'access_token': credential}),
                  );
                  credential = null;
                } else if (message['type'] == 'auth_ok' && credential == null) {
                  version = message['ha_version'] as String;
                  _ready.complete();
                } else if (message['type'] == 'auth_invalid') {
                  close(const LoginRejected());
                } else {
                  close(const HaFailure('Unexpected authentication response.'));
                }
              } else {
                _receive(message);
              }
            }
          } catch (_) {
            close(const HaFailure('Invalid feed. Reconnect to resync.'));
          }
        },
        onError: (Object _) => close(),
        onDone: () => close(),
      );
      await _ready.future.timeout(_timeout);
      _ping = Timer.periodic(const Duration(seconds: 30), (_) async {
        try {
          await _send('ping');
        } catch (_) {
          close();
        }
      });
      return await _bootstrap(selected, recoverMissing);
    } catch (_) {
      close();
      rethrow;
    }
  }

  void _receive(Json message) {
    final id = message['id'];
    if (message['type'] == 'event') {
      _events[id]?.call(message['event'] as Json);
      return;
    }
    final pending = _pending.remove(id);
    if (pending == null) return;
    if (message['type'] == 'pong' || message['success'] == true) {
      pending.complete(message['result']);
    } else {
      _events.remove(id);
      pending.completeError(const HaFailure('HA command unavailable.'));
    }
  }

  Future<dynamic> _send(
    String type, {
    Json args = const {},
    void Function(Json)? event,
    void Function(int)? onId,
  }) async {
    if (_closed) throw const HaFailure('Connection closed.');
    final id = ++_sequence;
    onId?.call(id);
    final pending = _pending[id] = Completer<dynamic>();
    if (event != null) _events[id] = event;
    try {
      _socket!.add(jsonEncode({'id': id, 'type': type, ...args}));
      return await pending.future.timeout(_timeout);
    } on TimeoutException {
      if (type == 'call_service') close();
      rethrow;
    } finally {
      _pending.remove(id);
    }
  }

  Future<dynamic> _optional(
    String type, {
    Json args = const {},
    void Function(Json)? event,
  }) async {
    try {
      return await _send(type, args: args, event: event);
    } catch (_) {
      return null;
    }
  }

  /// Keep the original command ID for unsubscribe, even if a view goes
  /// away before the server acknowledges the subscription.
  void Function() watchTemplate(
    String template,
    void Function(String?) update,
  ) {
    int? subscription;
    var stopped = false;

    void unsubscribe() {
      final id = subscription;
      if (id == null || _events.remove(id) == null || closed) return;
      unawaited(_optional('unsubscribe_events', args: {'subscription': id}));
    }

    Future<void> start() async {
      try {
        await _send(
          'render_template',
          args: {'template': template, 'report_errors': true},
          onId: (id) => subscription = id,
          event: (event) {
            if (stopped || closed) return;
            final result = event['result'];
            if (event.containsKey('result')) {
              update(result?.toString() ?? '');
            } else if (event.containsKey('error')) {
              update(null);
            }
          },
        );
      } catch (_) {
        if (!stopped && !closed) update(null);
        unsubscribe();
      }
    }

    final ready = start();
    return () {
      if (stopped) return;
      stopped = true;
      unawaited(ready.then((_) => unsubscribe()));
    };
  }

  Future<void> _subscribe() async {
    await _send(
      'subscribe_entities',
      event: (event) {
        final first = !_snapshot.isCompleted;
        store.apply(event, snapshot: first);
        events++;
        if (first) _snapshot.complete();
      },
    );
    await _snapshot.future.timeout(_timeout);
    if (_closed) throw const HaFailure('Feed interrupted before startup.');
  }

  Future<void> _read(String type) async {
    final value = await _optional(type);
    if (!_closed) metadata[type] = value;
  }

  void _invalidate(String name, Json event) {
    if (name == 'lovelace_updated' &&
        _path != null &&
        event['data'] is Json &&
        (event['data'] as Json).containsKey('url_path') &&
        (event['data']['url_path'] ?? 'lovelace') != _path) {
      return;
    }
    if (invalidated.add(name)) onInvalidated?.call();
    if (needsReload) onReload?.call();
    if (!_loading && registryCommands.containsKey(name)) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), _refreshRegistries);
  }

  Future<void> _refreshRegistries() async {
    if (_closed) return;
    _loading = true;
    final dirty = invalidated.where(registryCommands.containsKey).toList();
    invalidated.removeAll(dirty);
    await Future.wait(dirty.map((name) => _read(registryCommands[name]!)));
    if (_closed) return;
    try {
      registry = RegistryStore.from(metadata);
      _loading = false;
      onRegistry?.call();
      if (registryPending) _schedule();
    } catch (_) {
      close();
    }
  }

  Future<Dashboard> _bootstrap(String? selected, bool recoverMissing) async {
    unawaited(
      _optional(
        'supported_features',
        args: {
          'features': {'coalesce_messages': 1},
        },
      ),
    );
    for (final name in [
      'lovelace_updated',
      'panels_updated',
      ...registryCommands.keys,
    ]) {
      unawaited(
        _optional(
          'subscribe_events',
          args: {'event_type': name},
          event: (event) => _invalidate(name, event),
        ),
      );
    }
    unawaited(_read('lovelace/dashboards/list'));
    final results = await Future.wait<dynamic>([
      _send('get_panels'),
      _optional('frontend/get_user_data', args: {'key': 'core'}),
      _optional('frontend/get_system_data', args: {'key': 'core'}),
      _subscribe(),
      for (final type in [
        'auth/current_user',
        'get_config',
        ...registryCommands.values,
      ])
        _read(type),
    ], eagerError: true);
    panels = results.first as Json;
    registry = RegistryStore.from(metadata);
    final path =
        selected ??
        results[1]?['value']?['default_panel'] as String? ??
        results[2]?['value']?['default_panel'] as String? ??
        (panels.containsKey('home') ? 'home' : lovelacePaths.firstOrNull);
    if (path == null) throw const HaFailure('No accessible dashboard.');
    _path = path;
    Dashboard dashboard;
    try {
      dashboard = await load(path);
    } on HaFailure {
      if (!recoverMissing || _closed) rethrow;
      panels = await _send('get_panels') as Json;
      dashboard = Dashboard(path, 'unavailable', null);
    }
    if (_closed) throw const HaFailure('Connection interrupted.');
    _usable = dashboard.supported;
    _loading = false;
    if (registryPending) _schedule();
    return dashboard;
  }

  Iterable<String> get lovelacePaths =>
      panels.keys.where((key) => panels[key]['component_name'] == 'lovelace');

  bool accessible(String path) {
    final panel = panels[path];
    return panel is Json &&
        panel['url_path'] == path &&
        (panel['require_admin'] != true ||
            metadata['auth/current_user']?['is_admin'] == true) &&
        const ['home', 'lovelace'].contains(panel['component_name']);
  }

  /// Invalidation during a fetch stays dirty for another pass. A superseded
  /// fetch cannot publish a panel list, change the route or enable writes.
  Future<Dashboard?> select(String path) async {
    final ticket = ++_selection;
    switching = true;
    _path = path;
    bool obsolete() => closed || ticket != _selection;
    try {
      do {
        invalidated.remove('lovelace_updated');
        invalidated.remove('panels_updated');
        final fresh = await _send('get_panels') as Json;
        if (obsolete()) return null;
        panels = fresh;
        Dashboard next;
        try {
          next = await load(path);
        } on HaFailure {
          if (obsolete()) return null;
          final refreshed = await _send('get_panels') as Json;
          if (obsolete()) return null;
          panels = refreshed;
          next = Dashboard(path, 'unavailable', null);
        }
        if (obsolete()) return null;
        if (!needsReload) {
          _usable = next.supported;
          return next;
        }
      } while (!obsolete());
      return null;
    } catch (_) {
      if (!obsolete()) close();
      return null;
    } finally {
      if (!obsolete()) switching = false;
    }
  }

  Future<Dashboard> load(String path) async {
    final panel = panels[path];
    if (panel == null ||
        panel['url_path'] != path ||
        (panel['require_admin'] == true &&
            metadata['auth/current_user']?['is_admin'] != true)) {
      throw const HaFailure('Selected dashboard is unavailable.');
    }
    final component = panel['component_name'] as String;
    if (component != 'lovelace') return Dashboard(path, component, null);
    final config = await _send(
      'lovelace/config',
      args: {'url_path': path == 'lovelace' ? null : path, 'force': false},
    );
    if (config is! Json ||
        (config['views'] is! List && config['strategy'] is! Json)) {
      throw const HaFailure('Invalid Lovelace configuration.');
    }
    return Dashboard(path, component, config);
  }

  void close([HaFailure failure = const HaFailure('Connection closed.')]) {
    if (_closed) return;
    _closed = true;
    _ping?.cancel();
    _debounce?.cancel();
    if (!_snapshot.isCompleted) _snapshot.complete();
    _http.close(force: true);
    unawaited(_socket?.close());
    if (_socket != null && !_ready.isCompleted) _ready.completeError(failure);
    for (final pending in _pending.values) {
      pending.completeError(failure);
    }
    _pending.clear();
    _events.clear();
    onClosed?.call();
    onDisconnect?.call();
  }
}
