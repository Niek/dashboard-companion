import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/entity.dart';
import 'auth.dart';
import 'local_route.dart';

class Account {
  Account(this.credentials, this.user, this.path, this.readOnly, {this.layout});
  final Credentials credentials;
  final String user;
  final String path;
  final bool readOnly;
  final Json? layout;
}

class Vault {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static const _key = 'dashboard.account.v1';

  Future<Account?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    final data = jsonDecode(raw) as Json;
    final api = AuthApi(
      data['origin'] as String,
      allowLocalHttp: data['local'] == true,
    );
    final layout = data['layout'];
    final route = data['alternate'];
    final local = api.origin.startsWith('https:') && route is Json
        ? LocalRoute.restore(route, api.origin)
        : null;
    return Account(
      Credentials(
        api,
        data['secret'] as String,
        refreshable: data['oauth'] == true,
        local: local,
      ),
      data['user'] as String,
      data['path'] as String,
      data['readOnly'] != false,
      layout: layout is Json && layout['schema'] == 1 && layout['views'] is List
          ? layout
          : null,
    );
  }

  Future<void> save(Account account) {
    final auth = account.credentials;
    return _storage.write(
      key: _key,
      value: jsonEncode({
        'origin': auth.api.origin,
        'local': auth.api.origin.startsWith('http:'),
        'oauth': auth.refreshable,
        if (auth.local case final route?) 'alternate': route.toJson(),
        'secret': auth.secret,
        'user': account.user,
        'path': account.path,
        'readOnly': account.readOnly,
        if (account.layout != null) 'layout': account.layout,
      }),
    );
  }

  Future<void> clear() => _storage.delete(key: _key);
}
