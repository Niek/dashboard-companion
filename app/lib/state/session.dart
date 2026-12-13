import 'dart:async';

import '../core/auth/auth.dart';
import '../core/client/ha_client.dart';
import '../core/timing.dart';

class AccountChanged extends HaFailure {
  const AccountChanged() : super('Account changed. Sign in again.');
}

/// Owns the sole live feed. A reconnect stages its snapshot in a private
/// client until identity, permissions and the selected config are resolved.
class Session {
  Session(this.auth, this.readOnly);
  final Credentials auth;
  final bool readOnly;
  late HaClient client = HaClient(readOnly: readOnly);
  Dashboard? _dashboard;
  Dashboard get dashboard => _dashboard!;
  final _pending = <HaClient>{};
  Credentials? _local;
  Timer? _timer;
  bool _cancelled = false;
  int _generation = 0, _retry = 0;
  late String _path, _user;
  void Function()? onChange;
  void Function(HaFailure)? onEnded;

  void restore(String path, String user, Dashboard preview) {
    _path = path;
    _user = user;
    _dashboard = preview;
    client.close();
    unawaited(_reconnect());
  }

  void close() {
    _cancelled = true;
    _generation++;
    _timer?.cancel();
    _cancelPending();
    _local?.api.close();
    client.close();
  }

  void _cancelPending() {
    for (final attempt in _pending) {
      attempt.close();
    }
    _pending.clear();
  }

  /// HTTPS never waits for the LAN check. Finish on the first successful
  /// authentication, and bootstrap exactly one feed. If neither succeeds,
  /// only the primary server can invalidate the saved account.
  Future<HaClient> _race(int generation, bool refresh) {
    final winner = Completer<HaClient>();
    final route = auth.local;
    var left = route == null ? 1 : 2;
    Object primaryError = const HaFailure('Cancelled.');

    Future<void> attempt(bool local) async {
      final next = HaClient(readOnly: readOnly);
      _pending.add(next);
      try {
        var credentials = auth;
        if (local) {
          if (!await route!.matches() || next.closed || winner.isCompleted) {
            return;
          }
          credentials = _local ??= Credentials(
            AuthApi(route.origin, allowLocalHttp: route.cleartext),
            auth.secret,
            refreshable: auth.refreshable,
          );
        }
        if (_cancelled || generation != _generation) return;
        final origin = credentials.api.origin;
        await next.authenticate(
          origin,
          credentials.access(force: refresh),
          allowLocalHttp: origin.startsWith('http:'),
        );
        if (next.closed ||
            _cancelled ||
            generation != _generation ||
            winner.isCompleted) {
          return;
        }
        _pending.remove(next);
        _cancelPending();
        if (local) {
          auth.cancelRefresh();
        } else {
          _local?.cancelRefresh();
        }
        winner.complete(next);
        return;
      } catch (error) {
        if (!local) primaryError = error;
      } finally {
        if (_pending.remove(next)) next.close();
        if (--left == 0 && !winner.isCompleted) {
          winner.completeError(primaryError);
        }
      }
    }

    unawaited(attempt(false));
    if (route != null) unawaited(attempt(true));
    return winner.future;
  }

  Future<void> connect({String? path, String? expectedUser}) async {
    final generation = ++_generation;
    _cancelPending();
    for (var retry = 0; retry <= 1; retry++) {
      HaClient? next;
      try {
        DashboardTiming.mark('connect');
        next = await _race(generation, retry == 1);
        if (_cancelled || generation != _generation || next.closed) {
          throw const HaFailure('Cancelled.');
        }
        _pending.add(next);
        final result = await next.loadDashboard(
          path,
          true,
          _dashboard?.path == path &&
              (_dashboard?.component == 'cached' ||
                  _dashboard?.component == 'lovelace'),
        );
        if (_cancelled || generation != _generation || next.closed) {
          throw const HaFailure('Cancelled.');
        }
        final id = next.userId;
        if (id == null || id.isEmpty) {
          throw const HaFailure('Could not verify the current user.');
        }
        if (expectedUser != null && id != expectedUser) {
          throw const AccountChanged();
        }
        _pending.remove(next);
        final previous = client;
        previous.onDisconnect = previous.onReload = null;
        previous.close();
        client = next;
        _dashboard = result;
        _path = result.path;
        _user = id;
        _retry = 0;
        next.onDisconnect = _schedule;
        next.onReload = _invalidate;
        final snapshot = next.store;
        next.store = previous.store;
        next.store.replaceWith(snapshot);
        DashboardTiming.mark('connected');
        if (next.needsReload) _invalidate();
        return;
      } on LoginRejected {
        next?.close();
        if (_cancelled || generation != _generation) rethrow;
        if (!auth.refreshable || retry != 0) {
          client.close();
          rethrow;
        }
      } catch (_) {
        next?.close();
        if (generation == _generation) client.close();
        rethrow;
      } finally {
        _pending.remove(next);
      }
    }
  }

  bool _checking = false;

  /// A suspended TCP socket can look open long after the network dropped it.
  Future<void> resume() async {
    if (_checking || _cancelled || _dashboard == null || _pending.isNotEmpty) {
      return;
    }
    _checking = true;
    final current = client;
    try {
      if (!current.closed) {
        try {
          await current.checkConnection();
          return;
        } catch (_) {
          if (_cancelled || current != client) return;
          current.close();
        }
      }
      if (_pending.isEmpty) {
        _timer?.cancel();
        await _reconnect();
      }
    } finally {
      _checking = false;
    }
  }

  void _invalidate() {
    if (_cancelled || client.closed || client.switching) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 150), () => select(_path));
  }

  Future<void> select(String path) async {
    if (_cancelled) return;
    _timer?.cancel();
    _path = path;
    if (client.closed) {
      _cancelPending();
      await _reconnect();
      return;
    }
    final current = client;
    DashboardTiming.mark('select');
    final result = current.select(path);
    final ticket = current.selection;
    if (current.switching) onChange?.call();
    final selected = await result;
    if (selected == null ||
        _cancelled ||
        client != current ||
        current.closed ||
        ticket != current.selection) {
      return;
    }
    _dashboard = selected;
    DashboardTiming.mark('selected');
    onChange?.call();
  }

  void _schedule() {
    if (_cancelled || onChange == null) return;
    _timer?.cancel();
    final seconds = const [1, 2, 5, 15][_retry.clamp(0, 3)];
    _retry++;
    _timer = Timer(Duration(seconds: seconds), _reconnect);
    onChange?.call();
  }

  Future<void> _reconnect() async {
    final generation = _generation + 1;
    try {
      await connect(path: _path, expectedUser: _user);
      onChange?.call();
    } catch (error) {
      if (_cancelled || generation != _generation) return;
      if (error is LoginRejected || error is AccountChanged) {
        close();
        onEnded?.call(error as HaFailure);
      } else {
        _schedule();
      }
    }
  }
}
