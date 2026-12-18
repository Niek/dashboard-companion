import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/auth/auth.dart';
import '../core/auth/local_route.dart';
import '../core/auth/vault.dart';
import '../core/client/ha_client.dart';
import '../core/discovery/discovery.dart';
import '../core/models/entity.dart';
import '../core/timing.dart';
import '../state/layout_cache.dart';
import '../state/session.dart';
import 'app_link.dart';
import 'feed.dart';
import 'home.dart';

class Login extends StatefulWidget {
  const Login({super.key, this.vault, this.createApi = AuthApi.new});
  final Vault? vault;
  final AuthApi Function(String server, {required bool allowLocalHttp})
  createApi;
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> with WidgetsBindingObserver {
  late final vault = widget.vault ?? Vault();
  final server = TextEditingController();
  final token = TextEditingController();
  final discovery = Discovery();
  final fields = <String, TextEditingController>{};
  final selections = <String, String>{};
  Timer? timer;
  List<Server>? nearby;
  AuthApi? api;
  List<Json>? providers;
  LoginFlow? flow;
  Session? session;
  Account? saved;
  bool busy = true,
      allowHttp = false,
      manual = false,
      readOnly = false,
      storageError = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restore();
  }

  Future<void> _restore() async {
    try {
      saved = await vault.read();
      DashboardTiming.mark('vault');
      storageError = false;
      error = null;
    } catch (_) {
      storageError = true;
      error = 'Cannot read secure storage. Unlock your device and retry.';
    }
    if (!mounted) return;
    if (saved != null) {
      api = saved!.credentials.api;
      readOnly = saved!.readOnly;
      final account = saved!;
      if (account.layout != null) {
        final pending = session = Session(account.credentials, readOnly);
        _observe(pending);
        pending.restore(
          account.path,
          account.user,
          Dashboard(account.path, 'cached', account.layout),
        );
        setState(() => busy = false);
      } else {
        await _run(() => _open(account.credentials));
      }
    } else {
      setState(() => busy = false);
    }
  }

  void _clearFields() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    fields.clear();
    selections.clear();
    token.clear();
  }

  void _stopDiscovery() {
    if (timer == null) return;
    timer!.cancel();
    timer = null;
    unawaited(discovery.stop().catchError((_) {}));
  }

  Future<void> _scan() async {
    setState(() => nearby = []);
    timer = Timer(const Duration(seconds: 8), () {
      _stopDiscovery();
      if (mounted) setState(() {});
    });
    try {
      await discovery.start((results) {
        if (mounted && timer != null) setState(() => nearby = results);
      });
    } catch (_) {
      _stopDiscovery();
      if (mounted) {
        setState(() => error = 'Discovery unavailable. Enter the server URL.');
      }
    }
  }

  @override
  void dispose() {
    _stopDiscovery();
    _clearFields();
    token.dispose();
    WidgetsBinding.instance.removeObserver(this);
    server.dispose();
    session?.close();
    api?.close();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    FocusScope.of(context).unfocus();
    _stopDiscovery();
    setState(() {
      busy = true;
      error = null;
      nearby = null;
    });
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      session?.close();
      session = null;
      _clearFields();
      flow = null;
      providers = null;
      if (saved == null) {
        api?.close();
        api = null;
      }
      error = switch (e) {
        HaFailure f => f.reason,
        FormatException _ => 'Check the server URL and local HTTP setting.',
        PlatformException _ =>
          'Secure storage is unavailable. Unlock the device and retry.',
        _ => 'Cannot connect. Check the address, network and certificate.',
      };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _connect() async {
    api = widget.createApi(server.text, allowLocalHttp: allowHttp);
    if (manual) {
      final auth = Credentials(api!, token.text.trim());
      token.clear();
      await _open(auth);
    } else {
      final methods = await api!.providers();
      if (!mounted) return;
      providers = methods;
      if (methods.length == 1) await _step(methods.single);
    }
  }

  Future<void> _step([Json? provider]) async {
    final values = {
      ...selections,
      for (final entry in fields.entries) entry.key: entry.value.text,
    };
    _clearFields();
    if (provider != null) flow = LoginFlow(api!);
    final credentials = await (provider == null
        ? flow!.submit(values)
        : flow!.start(provider));
    if (!mounted) return;
    if (credentials != null) {
      flow = null;
      providers = null;
      await _open(credentials);
    } else {
      for (final f in flow!.fields) {
        if (f['type'] == 'string') fields[f['name']] = TextEditingController();
      }
      if (flow!.hasError) error = 'Check your sign-in details and try again.';
    }
  }

  Future<void> writes = Future.value();

  Future<void> _save(Session active) {
    final account = Account(
      active.auth,
      active.client.userId!,
      active.dashboard.path,
      readOnly,
      layout: layoutPreview(active.dashboard),
    );
    saved = account;
    final result = writes.then((_) => vault.save(account));
    writes = result.catchError((_) {});
    return result;
  }

  void _observe(Session active) {
    active.onChange = () {
      if (!mounted || session != active) return;
      final client = active.client;
      if (!client.closed && !client.switching && !client.needsReload) {
        unawaited(
          _save(active).catchError((_) {
            if (mounted && session == active) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Could not save dashboard preference.'),
                ),
              );
            }
          }),
        );
      }
      setState(() {});
    };
    active.onEnded = (failure) {
      if (!mounted || session != active) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      unawaited(
        _run(() async {
          await _logout();
          error = failure.reason;
        }),
      );
    };
  }

  Future<bool> _allowLocal(String origin) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Also use the local address?'),
          content: Text(
            'Home Assistant is available at $origin. Only allow HTTP on a trusted network. Tokens, states and commands can be read in transit.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('HTTPS only'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Allow HTTP'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _open(Credentials credentials) async {
    session?.close();
    final pending = session = Session(credentials, readOnly);
    await pending.connect(path: saved?.path, expectedUser: saved?.user);
    if (!mounted) return;
    if (saved == null && credentials.api.origin.startsWith('https:')) {
      final config = pending.client.metadata['get_config'];
      if (config is Json) {
        final route = await LocalRoute.lookup(
          credentials.api.origin,
          config,
          discovery,
        );
        if (!mounted) return;
        if (route != null &&
            (!route.cleartext || await _allowLocal(route.origin))) {
          credentials.local = route;
        }
      }
    }
    if (!mounted) return;
    _observe(pending);
    await _save(pending);
    if (pending.client.closed && mounted) {
      unawaited(pending.select(pending.dashboard.path));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(session?.resume());
  }

  Future<void> _logout() async {
    session?.close();
    session = null;
    await writes;
    await vault.clear();
    if (!mounted) return;
    api?.close();
    api = null;
    saved = null;
    storageError = false;
    readOnly = allowHttp = manual = false;
    server.clear();
    _clearFields();
  }

  Widget _field(Json field) {
    final key = field['name'] as String;
    final label = switch (key) {
      'user' => 'Account',
      'multi_factor_auth_module' => 'Verification method',
      'code' => 'Verification code',
      'username' => 'Username',
      _ => 'Password',
    };
    final decoration = InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    );
    if (field['type'] == 'select') {
      return DropdownButtonFormField<String>(
        key: ValueKey(field),
        isExpanded: true,
        decoration: decoration,
        items: [
          for (final option in field['options'] as List)
            DropdownMenuItem(
              value: option[0] as String,
              child: Text(
                (option[1] ?? option[0]).toString(),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: busy ? null : (v) => setState(() => selections[key] = v!),
      );
    }
    return TextField(
      controller: fields[key],
      enabled: !busy,
      key: ValueKey(field),
      decoration: decoration,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      obscureText: key != 'username',
      keyboardType: key == 'code' ? TextInputType.number : TextInputType.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = session;
    if (!busy && connected != null) {
      return HomePage(
        key: ObjectKey(connected),
        client: connected.client,
        dashboard: connected.dashboard,
        readOnly: connected.readOnly,
        logout: () => _run(_logout),
        reload: connected.select,
      );
    }
    final http = server.text.trim().toLowerCase().startsWith('http:');
    final signingIn = providers != null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.dashboard_rounded,
                        color: theme.colorScheme.primary,
                        size: 32,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Dashboard Companion',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (busy) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    const Text('Connecting…'),
                  ] else if (saved != null || storageError) ...[
                    if (saved != null) Text(saved!.credentials.api.origin),
                    FilledButton(
                      onPressed: () => saved == null
                          ? _restore()
                          : _run(() => _open(saved!.credentials)),
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: () => _run(_logout),
                      child: const Text('Forget account'),
                    ),
                  ] else if (signingIn) ...[
                    Text(api!.origin, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 16),
                    if (flow != null) ...[
                      for (final field in flow!.fields)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: _field(field),
                        ),
                      FilledButton(
                        onPressed:
                            flow!.fields.any(
                              (f) =>
                                  f['type'] == 'select' &&
                                  !selections.containsKey(f['name']),
                            )
                            ? null
                            : () => _run(() => _step()),
                        child: const Text('Sign in'),
                      ),
                    ] else ...[
                      if (providers!.isEmpty)
                        const Text(
                          'No providers available. Try a long-lived token.',
                        )
                      else
                        const Text('Choose a sign-in method'),
                      for (final provider in providers!)
                        FilledButton.tonal(
                          onPressed: () => _run(() => _step(provider)),
                          child: Text(
                            (provider['name'] ?? provider['type']).toString(),
                          ),
                        ),
                    ],
                    TextButton(
                      onPressed: () => setState(() {
                        _clearFields();
                        flow = null;
                        providers = null;
                        api?.close();
                        api = null;
                        error = null;
                      }),
                      child: const Text('Back to server'),
                    ),
                  ] else ...[
                    const Text(
                      'Connect to Home Assistant. Use a dedicated non-admin account on shared screens.',
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: timer == null ? _scan : null,
                        icon: const Icon(Icons.wifi_find),
                        label: Text(
                          timer == null ? 'Find nearby servers' : 'Searching…',
                        ),
                      ),
                    ),
                    if (nearby?.isEmpty == true && timer == null)
                      const Text('No servers found. Enter the address below.'),
                    for (final item in nearby ?? <Server>[])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.name),
                        subtitle: Text(item.origin),
                        onTap: () => setState(() {
                          _stopDiscovery();
                          nearby = null;
                          error = null;
                          allowHttp = false;
                          token.clear();
                          server.text = item.origin;
                        }),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: server,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Server URL',
                        hintText: 'https://home.example.org',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {
                        allowHttp = false;
                        token.clear();
                      }),
                    ),
                    if (http)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: allowHttp,
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (v) =>
                            setState(() => allowHttp = v ?? false),
                        title: const Text(
                          'Allow HTTP for this local IP. Anyone on the network could read your credentials and states.',
                        ),
                      ),
                    if (manual)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                          controller: token,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          enableIMEPersonalizedLearning: false,
                          decoration: const InputDecoration(
                            labelText: 'Long-lived access token',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: readOnly,
                      onChanged: (v) => setState(() => readOnly = v),
                      title: const Text('Read-only mode'),
                    ),
                    FilledButton(
                      onPressed: http && !allowHttp
                          ? null
                          : () => _run(_connect),
                      child: const Text('Connect'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        manual = !manual;
                        token.clear();
                        error = null;
                      }),
                      child: Text(
                        manual
                            ? 'Use Home Assistant sign-in'
                            : 'Use a long-lived token',
                      ),
                    ),
                    Text(
                      'This device remembers your account until you sign out.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const Divider(height: 28),
                    Text('Offline replay', style: theme.textTheme.titleSmall),
                    Row(
                      children: [
                        for (final count in [50, 2000])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: OutlinedButton(
                                onPressed: () {
                                  _stopDiscovery();
                                  token.clear();
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => Feed(replayCount: count),
                                    ),
                                  );
                                },
                                child: Text(
                                  count == 50
                                      ? '50 entities'
                                      : '2,000 entities',
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (!busy)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        for (final link in AppLink.values)
                          TextButton(
                            onPressed: () => link.open(context),
                            child: Text(link.label),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
