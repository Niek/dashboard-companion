import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../client/endpoint.dart';
import '../client/ha_client.dart';
import '../models/entity.dart';
import 'local_route.dart';

const clientId = 'https://niek.nl/dashboard-companion/';
const unsupported = HaFailure(
  'This sign-in step is unsupported. Try a long-lived token.',
);

String _base64(List<int> data) => base64Url.encode(data).replaceAll('=', '');
String challenge(String verifier) =>
    _base64(sha256.convert(ascii.encode(verifier)).bytes);

class AuthApi {
  AuthApi(String server, {bool allowLocalHttp = false})
    : origin = socketEndpoint(
        server,
        allowLocalHttp: allowLocalHttp,
      ).replace(scheme: Uri.parse(server.trim()).scheme, path: '').origin;

  final String origin;
  var _http = UpgradeClient();
  void close() => _http.close(force: true);

  void reset() {
    close();
    _http = UpgradeClient();
  }

  Future<Json> _request(String path, {Json? body, bool form = false}) async {
    final req = await _http.openUrl(
      body == null ? 'GET' : 'POST',
      Uri.parse('$origin/auth/$path'),
    );
    if (body != null) {
      req.headers.set(
        'content-type',
        form ? 'application/x-www-form-urlencoded' : 'application/json',
      );
      req.add(
        utf8.encode(
          form
              ? Uri(queryParameters: body.cast<String, String>()).query
              : jsonEncode(body),
        ),
      );
    }
    final response = await req.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      if (form && [400, 401, 403].contains(response.statusCode)) {
        throw const LoginRejected();
      }
      throw HaFailure(
        form ? 'Sign-in expired. Sign in again.' : 'Home Assistant refused the request. Check the server and try again.',
      );
    }
    return jsonDecode(await response.transform(utf8.decoder).join()) as Json;
  }

  Future<Json> request(String path, {Json? body, bool form = false}) =>
      _request(path, body: body, form: form).timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          reset();
          throw const HaFailure('Login timed out. Start again.');
        },
      );

  Future<List<Json>> providers() async {
    final result = await request('providers');
    return (result['providers'] as List).cast<Json>();
  }

  Future<Json> token(Json fields) =>
      request('token', form: true, body: {'client_id': clientId, ...fields});
}

class LoginFlow {
  LoginFlow(this.api);
  final AuthApi api;
  String? _verifier;
  String? _flow;
  List<Json> fields = [];
  bool hasError = false;

  Future<Credentials?> start(Json provider) async {
    final random = Random.secure();
    _verifier = _base64(List.generate(32, (_) => random.nextInt(256)));
    return _step('login_flow', {
      'redirect_uri': '${clientId}callback',
      'handler': [provider['type'], provider['id']],
      'code_challenge': challenge(_verifier!),
      'code_challenge_method': 'S256',
    });
  }

  Future<Credentials?> submit(Map<String, String> values) {
    if (_flow == null || _verifier == null) throw unsupported;
    return _step('login_flow/$_flow', {
      for (final field in fields)
        field['name'] as String: values[field['name']] ?? '',
    });
  }

  Future<Credentials?> _step(String path, Json input) async {
    final result = await api.request(
      path,
      body: {'client_id': clientId, ...input},
    );
    _flow = null;
    fields = [];
    switch (result['type']) {
      case 'create_entry':
        final verifier = _verifier!;
        _verifier = null;
        final data = await api.token({
          'grant_type': 'authorization_code',
          'code': result['result'] as String,
          'code_verifier': verifier,
        });
        return Credentials.oauth(api, data);
      case 'form':
        final id = result['flow_id'] as String;
        if (!RegExp(r'^[\w-]+$').hasMatch(id)) throw unsupported;
        final schema = (result['data_schema'] as List).cast<Json>();
        for (final field in schema) {
          if (field['type'] == 'string' &&
              ['username', 'password', 'code'].contains(field['name'])) {
            continue;
          }
          if (field['type'] == 'select' &&
              ['user', 'multi_factor_auth_module'].contains(field['name']) &&
              field['options'] is List &&
              (field['options'] as List).isNotEmpty &&
              (field['options'] as List).every(
                (o) => o is List && o.length == 2 && o.first is String,
              )) {
            continue;
          }
          throw unsupported;
        }
        _flow = id;
        fields = schema;
        hasError = (result['errors'] as Json?)?.isNotEmpty ?? false;
        return null;
      case 'abort':
        throw const HaFailure(
          'Home Assistant ended sign-in. Please start again.',
        );
      default:
        throw unsupported;
    }
  }
}

class Credentials {
  Credentials(this.api, this.secret, {this.refreshable = false, this.local}) {
    if (secret.trim().isEmpty) throw const HaFailure('Enter a token.');
  }
  Credentials.oauth(AuthApi api, Json data)
    : this._oauth(api, data['refresh_token'] as String, data);
  Credentials._oauth(this.api, this.secret, Json data) : refreshable = true {
    _update(data);
  }

  final AuthApi api;
  LocalRoute? local;
  final bool refreshable;
  final String secret;
  String? _access;
  DateTime? _expires;
  Future<String>? _inFlight;

  void _update(Json data) {
    _access = data['access_token'] as String;
    _expires = DateTime.now().add(
      Duration(seconds: (data['expires_in'] as num).toInt() - 30),
    );
  }

  Future<String> access({bool force = false}) {
    if (!refreshable) return Future.value(secret);
    if (_inFlight != null) return _inFlight!;
    if (!force && _access != null && DateTime.now().isBefore(_expires!)) {
      return Future.value(_access!);
    }
    final request = _inFlight = _refresh();
    return request.whenComplete(() {
      if (_inFlight == request) _inFlight = null;
    });
  }

  void cancelRefresh() {
    if (_inFlight == null) return;
    _inFlight = null;
    api.reset();
  }

  Future<String> _refresh() async {
    final result = await api.token({
      'grant_type': 'refresh_token',
      'refresh_token': secret,
    });
    _update(result);
    return _access!;
  }
}
