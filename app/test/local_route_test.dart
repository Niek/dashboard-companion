import 'dart:convert';
import 'dart:typed_data';

import 'package:dashboard_companion/core/auth/auth.dart';
import 'package:dashboard_companion/core/auth/local_route.dart';
import 'package:dashboard_companion/core/auth/vault.dart';
import 'package:dashboard_companion/core/discovery/discovery.dart';
import 'package:dashboard_companion/core/discovery/instance_probe.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const local = 'http://192.168.1.25:8123';
  const primary = 'https://example.org';
  const uuid = '0123456789abcdef0123456789abcdef';
  Uint8List reply(List<String> fields, {int type = 16}) {
    final txt = [
      for (final field in fields) ...[field.length, ...utf8.encode(field)],
    ];
    return Uint8List.fromList([
      0,
      7,
      132,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      type,
      0,
      1,
      0,
      0,
      0,
      60,
      0,
      txt.length,
      ...txt,
    ]);
  }

  test('direct mDNS accepts only matching, complete TXT answers', () {
    final fields = ['uuid=$uuid', 'external_url=$primary'];
    final valid = reply(fields);
    expect(InstanceProbe.parse(valid, 7, primary), uuid);
    expect(InstanceProbe.parse(valid, 9, primary), isNull);
    expect(InstanceProbe.parse(valid, 7, 'https://other.invalid'), isNull);
    expect(InstanceProbe.parse(reply(fields, type: 1), 7, primary), isNull);
    expect(
      InstanceProbe.parse(reply(['prefixuuid=$uuid', fields.last]), 7, primary),
      isNull,
    );
    for (var n = 0; n < valid.length; n++) {
      expect(
        InstanceProbe.parse(Uint8List.sublistView(valid, 0, n), 7, primary),
        isNull,
      );
    }
    valid[2] = 0;
    expect(InstanceProbe.parse(valid, 7, primary), isNull);
  });

  test('ignore duplicates, unsafe URLs and unverified HTTP routes', () async {
    for (final url in [
      primary,
      'http://8.8.8.8',
      'http://user@192.168.1.1',
      'http://10.0.0.1/other',
      local,
    ]) {
      expect(LocalRoute.restore({'origin': url}, primary), isNull);
    }
    final secure = await LocalRoute.lookup(primary, {
      'internal_url': 'https://home.example.org',
    }, Discovery());
    expect(secure!.origin, 'https://home.example.org');
    expect(await secure.matches(), isTrue);
  });

  test('vault keeps both routes and instance identity, ignores previous SSID pairing', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final vault = Vault();
    final api = AuthApi(primary);
    addTearDown(api.close);
    final credentials = Credentials(
      api,
      'manual',
      local: LocalRoute(local, primary, uuid),
    );
    final account = Account(credentials, 'user', 'home', true);
    await vault.save(account);
    final saved = (await vault.read())!.credentials;
    addTearDown(saved.api.close);
    expect(saved.api.origin, primary);
    expect(saved.local!.origin, local);
    expect(saved.local!.instanceId, uuid);
    await vault.clear();
    expect(await vault.read(), isNull);
    FlutterSecureStorage.setMockInitialValues({
      'dashboard.account.v1': jsonEncode({
        'origin': primary,
        'user': 'user',
        'path': 'home',
        'secret': 'manual',
        'homeWifi': {'origin': local, 'network': 'home', 'allowHttp': true},
      }),
    });
    final old = (await vault.read())!.credentials;
    addTearDown(old.api.close);
    expect(old.local, isNull);
  });
}
