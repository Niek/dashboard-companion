import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/auth/auth.dart';
import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/core/discovery/discovery.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late AuthApi api;
  late String origin;
  final requests = <({String path, Json data})>[];
  final responses = <Json>[];
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    api = AuthApi(origin, allowLocalHttp: true);
    requests.clear();
    responses.clear();
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final Json data = raw.isEmpty
          ? {}
          : req.uri.path == '/auth/token'
          ? Uri.splitQueryString(raw)
          : jsonDecode(raw) as Json;
      requests.add((path: req.uri.path, data: data));
      if (req.uri.path == '/auth/redirect') {
        await req.response.redirect(Uri.parse('$origin/other'));
        return;
      }
      req.response.write(jsonEncode(responses.removeAt(0)));
      await req.response.close();
    });
  });
  tearDown(() async {
    api.close();
    await server.close(force: true);
  });
  const provider = {'type': 'homeassistant', 'id': null};
  const entry = {'type': 'create_entry', 'result': 'authorization'};
  const tokens = {
    'refresh_token': 'refresh',
    'access_token': 'short',
    'expires_in': 1800,
  };
  Json form(List<Json> fields, {Json errors = const {}}) => {
    'flow_id': 'abc',
    'type': 'form',
    'data_schema': fields,
    'errors': errors,
  };
  test(
    'provider, password, MFA selection, invalid code, PKCE and shared refresh',
    () async {
      responses.addAll([
        {
          'providers': [provider],
        },
        form([
          {'type': 'string', 'name': 'username'},
          {'type': 'string', 'name': 'password'},
        ]),
        form([
          {
            'type': 'select',
            'name': 'multi_factor_auth_module',
            'options': [
              ['totp', 'Time based'],
            ],
          },
        ]),
        form([
          {'type': 'string', 'name': 'code'},
        ]),
        form(
          [
            {'type': 'string', 'name': 'code'},
          ],
          errors: {'base': 'invalid_code'},
        ),
        entry,
        tokens,
        {'access_token': 'renewed', 'expires_in': 1800},
      ]);
      final flow = LoginFlow(api);
      expect(await flow.start((await api.providers()).single), isNull);
      await flow.submit({'username': 'test', 'password': 'transient'});
      await flow.submit({'multi_factor_auth_module': 'totp'});
      await flow.submit({'code': 'bad'});
      expect(flow.hasError, isTrue);
      final auth = (await flow.submit({
        'code': '000000',
        'password': 'ignored',
      }))!;
      expect(await auth.access(), 'short');
      expect(
        await Future.wait([
          auth.access(force: true),
          auth.access(force: true),
          auth.access(),
        ]),
        ['renewed', 'renewed', 'renewed'],
      );
      expect(requests, hasLength(8));
      expect(requests[1].data['handler'], ['homeassistant', null]);
      expect(requests[1].data['code_challenge_method'], 'S256');
      expect(
        requests[1].data['code_challenge'],
        challenge(requests[6].data['code_verifier']),
      );
      expect(requests[5].data, {'client_id': clientId, 'code': '000000'});
      expect(requests[5].path, '/auth/login_flow/abc');
      expect(requests.last.data, {
        'grant_type': 'refresh_token',
        'client_id': clientId,
        'refresh_token': 'refresh',
      });
      expect(
        challenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    },
  );
  test(
    'trusted selection, immediate completion and unique challenges',
    () async {
      responses.addAll([
        form([
          {
            'type': 'select',
            'name': 'user',
            'options': [
              ['abc', 'Panel'],
            ],
          },
        ]),
        entry,
        tokens,
        entry,
        tokens,
      ]);
      final flow = LoginFlow(api);
      const trusted = {'type': 'trusted_networks', 'id': 'local'};
      await flow.start(trusted);
      expect((await flow.submit({'user': 'abc'}))!.secret, 'refresh');
      expect(requests[1].data['user'], 'abc');
      expect((await flow.start(trusted))!.secret, 'refresh');
      expect(
        requests[0].data['code_challenge'],
        isNot(requests[3].data['code_challenge']),
      );
    },
  );
  test(
    'unsupported, expired and redirected flows stop without follow-up requests',
    () async {
      responses.addAll([
        {'type': 'abort'},
        {'type': 'external'},
        form([
          {'name': 'url', 'type': 'string'},
        ]),
      ]);
      for (var i = 0; i < 3; i++) {
        await expectLater(
          LoginFlow(api).start(provider),
          throwsA(isA<HaFailure>()),
        );
      }
      await expectLater(api.request('redirect'), throwsA(isA<HaFailure>()));
      expect(requests, hasLength(4));
      expect(await Credentials(api, 'manual').access(force: true), 'manual');
      expect(requests, hasLength(4));
      expect(() => AuthApi(origin), throwsFormatException);
    },
  );
  test(
    'discovery deduplicates and discards malformed and untrusted origins',
    () {
      final list = Discovery.parse([
        {'name': 'House', 'url': origin, 'external': 'https://example.org/'},
        {
          'name': 'Other',
          'url': 'http://192.168.1.12:8123',
          'external': 'https://example.org',
        },
        {
          'name': 'Invalid',
          'url': 'https://example.org/?token=data',
          'external': 'https://name:pw@example.org',
        },
      ]);
      expect(list.single.origin, 'https://example.org');
      expect(list.single.name, 'House');
    },
  );

  test(
    'discovery prefers HTTPS and keeps distinct servers with the same name',
    () {
      final list = Discovery.parse([
        {'name': 'Home', 'url': origin, 'external': 'https://one.example.org'},
        {
          'name': 'Home',
          'url': 'https://two.example.org/',
          'external': 'http://192.168.1.12:8123',
        },
      ]);
      expect(list.map((s) => s.origin), [
        'https://one.example.org',
        'https://two.example.org',
      ]);
    },
  );

  test(
    'discovery keeps local-only servers and rejects invalid alternatives',
    () {
      final list = Discovery.parse([
        {'name': 'Local', 'url': origin},
        {
          'name': 'Cabin',
          'url': 'http://192.168.1.20:8123',
          'external': 'https://example.org/?token=data',
        },
        {'name': 'Unsafe', 'url': 'http://example.org'},
      ]);
      expect(list.map((s) => s.origin), [origin, 'http://192.168.1.20:8123']);
    },
  );
}
