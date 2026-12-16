import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../lovelace/areas_dashboard.dart';
import '../../state/entity_store.dart';
import '../../state/registry_store.dart';
import '../models/entity.dart';
import '../timing.dart';
import 'dashboard_images.dart';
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
  DashboardImages? _images;

  Future<String> _resolveImage(String source) async {
    final media = source.startsWith('media-source://');
    final result = media
        ? await _send(
            'media_source/resolve_media',
            args: {'media_content_id': source},
          )
        : await _send('auth/sign_path', args: {'path': source, 'expires': 30});
    return result[media ? 'url' : 'path'] as String;
  }

  bool canReuseImage(String source) =>
      !closed &&
      !refreshing &&
      !registryPending &&
      _images?.canReuse(source) == true;

  Future<Uint8List> loadImage(String source) async {
    final images = _images;
    if (closed || images == null || switching || needsReload) {
      throw const HaFailure('Image unavailable.');
    }
    try {
      return await images.load(source);
    } catch (_) {
      // Network exceptions can contain signed URLs.
      throw const HaFailure('Image unavailable.');
    }
  }

  final _pending = <int, Completer<dynamic>>{};
  final _events = <int, void Function(Json)>{};
  Completer<void>? _authenticating;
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
  // The dirty flags are consumed before the registry requests complete.
  bool get registryPending =>
      _loading || invalidated.any(registryCommands.containsKey);
  Timer? _debounce;
  bool _loading = false;
  String? _path;
  // Valid only for this socket and only with both invalidation streams.
  static const _cacheLimit = 5;
  final _dashboards = <String, Dashboard>{};
  final _watching = <String>{};

  Future<void> _watch(String name) async {
    try {
      await _send(
        'subscribe_events',
        args: {'event_type': name},
        event: (event) => _invalidate(name, event),
      );
      _watching.add(name);
    } catch (_) {
      // Servers can deny a subscription. Fall back to loading on selection.
    }
  }

  void _remember(Dashboard dashboard) {
    if (_closed || needsReload || !dashboard.supported) return;
    _dashboards.remove(dashboard.path);
    if (_dashboards.length >= _cacheLimit) {
      _dashboards.remove(_dashboards.keys.first);
    }
    _dashboards[dashboard.path] = dashboard;
  }

  bool get needsReload =>
      invalidated.contains('panels_updated') ||
      invalidated.contains('lovelace_updated');
  bool get refreshing => !closed && (switching || needsReload);
  bool get canWrite => supportsControls && !refreshing && !registryPending;

  // Keep controls mounted while a dashboard or registry refresh blocks writes.
  bool get supportsControls =>
      !readOnly &&
      _usable &&
      !_closed &&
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
    FutureOr<String> token, {
    bool allowLocalHttp = false,
    String? selected,
    bool recoverMissing = false,
    bool knownLovelace = false,
  }) async {
    await authenticate(server, token, allowLocalHttp: allowLocalHttp);
    return loadDashboard(selected, recoverMissing, knownLovelace);
  }

  /// Only the winning authenticated socket may subscribe or fetch a dashboard.
  Future<Dashboard> loadDashboard(
    String? selected,
    bool recoverMissing,
    bool knownLovelace,
  ) async {
    try {
      return await _bootstrap(selected, recoverMissing, knownLovelace);
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<void> authenticate(
    String server,
    FutureOr<String> token, {
    bool allowLocalHttp = false,
  }) async {
    final uri = socketEndpoint(server, allowLocalHttp: allowLocalHttp);
    if (token is String && token.trim().isEmpty) {
      throw const HaFailure('Enter an access token.');
    }
    try {
      // The WebSocket upgrade is anonymous. Authenticate only after both
      // operations complete. close() also owns a socket staged during refresh.
      String? credential;
      await Future.wait<void>([
        Future<String>.value(token).then((value) {
          credential = value.trim();
          DashboardTiming.mark('token');
        }),
        WebSocket.connect(
          uri.toString(),
          customClient: _http,
        ).timeout(_timeout).then((socket) {
          if (_closed) {
            unawaited(socket.close());
            throw const HaFailure('Connection cancelled.');
          }
          DashboardTiming.mark('socket');
          _socket = socket;
        }),
      ], eagerError: true);
      if (_closed) throw const HaFailure('Connection cancelled.');
      if (credential!.isEmpty) throw const HaFailure('Enter an access token.');
      final socket = _socket!;
      final ready = _authenticating = Completer<void>();
      socket.listen(
        (frame) {
          try {
            final measure = DashboardTiming.enabled && !_snapshot.isCompleted;
            final decode = measure ? (Stopwatch()..start()) : null;
            final decoded = jsonDecode(frame as String);
            if (measure && frame.length > 10000) {
              DashboardTiming.mark('json', decode);
            }
            for (final Json message in decoded is List ? decoded : [decoded]) {
              if (_closed) break;
              if (!ready.isCompleted) {
                if (message['type'] == 'auth_required' && credential != null) {
                  socket.add(
                    jsonEncode({'type': 'auth', 'access_token': credential}),
                  );
                  credential = null;
                } else if (message['type'] == 'auth_ok' && credential == null) {
                  version = message['ha_version'] as String;
                  ready.complete();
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
      await ready.future.timeout(_timeout);
      _authenticating = null;
      _images = DashboardImages(
        Uri.parse(server.trim()),
        _resolveImage,
        (id) => store[id] != null && registry.visible(id),
      );
      DashboardTiming.mark('auth');
      _ping = Timer.periodic(const Duration(seconds: 30), (_) async {
        try {
          await _send('ping');
        } catch (_) {
          close();
        }
      });
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<void> checkConnection() async {
    await _send('ping').timeout(const Duration(seconds: 2));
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
      final watch = DashboardTiming.enabled ? (Stopwatch()..start()) : null;
      final result = await pending.future.timeout(_timeout);
      if (DashboardTiming.enabled &&
          type != 'subscribe_events' &&
          type != 'ping') {
        DashboardTiming.mark(type, watch);
      }
      return result;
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
  ) => watchTemplateResult(template, (value) => update(value?.toString()));

  /// Preserve structured render_template results for cards that expect lists.
  void Function() watchTemplateResult(
    String template,
    void Function(Object?) update, {
    Json? config,
  }) {
    return _watchStream(
      'render_template',
      {
        'template': template,
        'report_errors': true,
        if (config != null)
          'variables': {
            'config': config,
            'user': metadata['auth/current_user']?['name'],
          },
      },
      (event) {
        if (event == null || event.containsKey('error')) {
          update(null);
        } else if (event.containsKey('result')) {
          update(event['result'] ?? (config == null ? '' : null));
        }
      },
    );
  }

  void Function() watchForecast(
    String entityId,
    String type,
    void Function(List<Json>) update,
  ) => _watchStream(
    'weather/subscribe_forecast',
    {'entity_id': entityId, 'forecast_type': type},
    (event) {
      final rows = event?['forecast'];
      update(rows is List ? rows.whereType<Json>().toList() : const []);
    },
  );

  void Function() _watchStream(
    String type,
    Json args,
    void Function(Json?) update,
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
          type,
          args: args,
          onId: (id) => subscription = id,
          event: (event) {
            if (!stopped && !closed) update(event);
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

  /// Read one fresh state when a service reply beats the normal feed.
  /// Never replace the full subscription or overwrite a newer live delta.
  Future<void> refreshEntity(String id) async {
    if (closed || store[id] == null) return;
    final generation = selection;
    final first = Completer<Json?>();
    final stop = _watchStream(
      'subscribe_entities',
      {
        'entity_ids': [id],
      },
      (event) {
        if (!first.isCompleted) first.complete(event);
      },
    );
    try {
      final snapshot = await first.future.timeout(_timeout);
      final current = store[id];
      if (closed || selection != generation || current == null) return;
      final additions = snapshot?['a'];
      if (additions is! Json) return;
      final data = additions[id];
      if (data is Json && Entity.decode(data).updated > current.updated) {
        store.apply({
          'a': {id: data},
        });
      }
    } on TimeoutException {
      // The main subscription still owns the last confirmed state.
    } on TypeError {
      // Ignore a malformed snapshot without breaking the live subscription.
    } finally {
      stop();
    }
  }

  Future<void> _subscribe() async {
    await _send(
      'subscribe_entities',
      event: (event) {
        final first = !_snapshot.isCompleted;
        final watch = DashboardTiming.enabled && first
            ? (Stopwatch()..start())
            : null;
        store.apply(event, snapshot: first);
        if (first) DashboardTiming.mark('snapshot', watch);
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
    final data = event['data'];
    if (name == 'lovelace_updated' &&
        data is Json &&
        data.containsKey('url_path')) {
      final path = data['url_path'] ?? 'lovelace';
      _dashboards.remove(path);
      if (_path != null && path != _path) return;
    } else if (name == 'panels_updated' || name == 'lovelace_updated') {
      _dashboards.clear();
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

  Future<Dashboard> _bootstrap(
    String? selected,
    bool recoverMissing,
    bool knownLovelace,
  ) async {
    _loading = true;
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
      unawaited(_watch(name));
    }
    final config = knownLovelace && selected != null ? _config(selected) : null;
    final results = await Future.wait<dynamic>([
      _send('get_panels'),
      if (selected == null) ...[
        _optional('frontend/get_user_data', args: {'key': 'core'}),
        _optional('frontend/get_system_data', args: {'key': 'core'}),
      ],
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
      dashboard = await _load(path, config);
    } on HaFailure {
      if (!recoverMissing || _closed) rethrow;
      panels = await _send('get_panels') as Json;
      dashboard = Dashboard(path, 'unavailable', null);
    }
    if (_closed) throw const HaFailure('Connection interrupted.');
    _remember(dashboard);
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
    // A repeat selection is an explicit refresh, including automatic reloads.
    final canReuse =
        path != _path &&
        !switching &&
        !needsReload &&
        _watching.contains('panels_updated') &&
        _watching.contains('lovelace_updated') &&
        accessible(path);
    final cached = canReuse ? _dashboards[path] : null;
    _path = path;
    if (cached != null) {
      DashboardTiming.mark('cacheHit');
      _remember(cached);
      _usable = true;
      return cached;
    }
    switching = true;
    _dashboards.remove(path);
    bool obsolete() => closed || ticket != _selection;
    try {
      do {
        invalidated.remove('lovelace_updated');
        invalidated.remove('panels_updated');
        final config =
            accessible(path) && panels[path]['component_name'] == 'lovelace'
            ? _config(path)
            : null;
        final fresh = await _send('get_panels') as Json;
        if (obsolete()) return null;
        panels = fresh;
        _dashboards.removeWhere(
          (key, value) =>
              !accessible(key) ||
              panels[key]['component_name'] != value.component,
        );
        Dashboard next;
        try {
          next = await _load(path, config);
        } on HaFailure {
          if (obsolete()) return null;
          final refreshed = await _send('get_panels') as Json;
          if (obsolete()) return null;
          panels = refreshed;
          _dashboards.clear();
          next = Dashboard(path, 'unavailable', null);
        }
        if (obsolete()) return null;
        if (!needsReload) {
          _remember(next);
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

  Future<Dashboard> load(String path) => _load(path, null);

  // Speculative replies never publish until fresh panel access is verified.
  Future<dynamic> _config(String path) => _optional(
    'lovelace/config',
    args: {'url_path': path == 'lovelace' ? null : path, 'force': false},
  );

  Future<Dashboard> _load(String path, Future<dynamic>? pending) async {
    final panel = panels[path];
    if (panel == null ||
        panel['url_path'] != path ||
        (panel['require_admin'] == true &&
            metadata['auth/current_user']?['is_admin'] != true)) {
      throw const HaFailure('Selected dashboard is unavailable.');
    }
    final component = panel['component_name'] as String;
    if (component != 'lovelace') return Dashboard(path, component, null);
    final config = await (pending ?? _config(path));
    if (config is! Json ||
        (config['views'] is! List && config['strategy'] is! Json)) {
      throw const HaFailure('Invalid Lovelace configuration.');
    }
    return Dashboard(path, component, config);
  }

  void close([HaFailure failure = const HaFailure('Connection closed.')]) {
    if (_closed) return;
    _closed = true;
    _dashboards.clear();
    _ping?.cancel();
    _debounce?.cancel();
    if (!_snapshot.isCompleted) _snapshot.complete();
    _images?.close();
    _http.close(force: true);
    unawaited(_socket?.close());
    final ready = _authenticating;
    if (ready != null && !ready.isCompleted) ready.completeError(failure);
    for (final pending in _pending.values) {
      pending.completeError(failure);
    }
    _pending.clear();
    _events.clear();
    onClosed?.call();
    onDisconnect?.call();
  }
}
