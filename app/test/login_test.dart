import 'package:dashboard_companion/core/auth/auth.dart';
import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/ui/login.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LoginApi extends AuthApi {
  _LoginApi(this.methods) : super('https://ha.example.org');
  final List<Json> methods;
  final handlers = <List>[];

  @override
  Future<Json> request(String path, {Json? body, bool form = false}) async {
    if (path == 'providers') return {'providers': methods};
    expect(path, 'login_flow');
    handlers.add(body!['handler'] as List);
    return {
      'type': 'form',
      'flow_id': 'example',
      'data_schema': [
        {'type': 'string', 'name': 'username'},
        {'type': 'string', 'name': 'password'},
      ],
    };
  }
}

void main() {
  const local = {
    'type': 'homeassistant',
    'id': null,
    'name': 'Home Assistant Local',
  };
  const trusted = {
    'type': 'trusted_networks',
    'id': 'lan',
    'name': 'Trusted Networks',
  };

  Future<_LoginApi> connect(WidgetTester tester, List<Json> methods) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _LoginApi(methods);
    await tester.pumpWidget(
      MaterialApp(
        home: Login(createApi: (server, {required allowLocalHttp}) => api),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), api.origin);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('a single method opens the password form directly', (
    tester,
  ) async {
    final api = await connect(tester, [local]);
    expect(api.handlers, [
      ['homeassistant', null],
    ]);
    expect(find.text('Home Assistant Local'), findsNothing);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    await tester.tap(find.text('Back to server'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text(api.origin), findsOneWidget);
  });

  testWidgets('multiple methods wait for an explicit choice', (tester) async {
    final api = await connect(tester, [trusted, local]);
    expect(api.handlers, isEmpty);
    expect(find.text('Choose a sign-in method'), findsOneWidget);
    expect(find.text('Trusted Networks'), findsOneWidget);
    await tester.tap(find.text('Home Assistant Local'));
    await tester.pumpAndSettle();
    expect(api.handlers, [
      ['homeassistant', null],
    ]);
    expect(find.text('Username'), findsOneWidget);
  });

  testWidgets('no methods keeps the manual token fallback', (tester) async {
    final api = await connect(tester, []);
    expect(api.handlers, isEmpty);
    expect(find.textContaining('No providers available'), findsOneWidget);
    expect(find.text('Back to server'), findsOneWidget);
  });
}
