import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/client/ha_client.dart';
import 'package:dashboard_companion/lovelace/inventory.dart';

Future<void> main(List<String> args) async {
  final local = args.contains('--allow-local-http');
  final options = args.where((arg) => arg != '--allow-local-http').toList();
  if (options.length != 1 || stdin.hasTerminal) {
    stderr.writeln(
      'Pipe a token on stdin. Usage: dart tool/probe.dart [--allow-local-http] ORIGIN',
    );
    exitCode = 64;
    return;
  }
  final client = HaClient();
  try {
    final timer = Stopwatch()..start();
    final initial = await client.connect(
      options.single,
      stdin.readLineSync() ?? '',
      allowLocalHttp: local,
    );
    final elapsed = timer.elapsedMilliseconds;
    final inventory = Inventory();
    int unavailable = 0;
    for (final path in client.lovelacePaths) {
      try {
        final dashboard = path == initial.path
            ? initial
            : await client.load(path);
        inventory.add(dashboard.config!);
      } catch (_) {
        unavailable++;
      }
    }
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'version': client.version,
        'bootstrapMs': elapsed,
        'entities': client.store.length,
        'feedEvents': client.events,
        'initialComponent': initial.component,
        'unavailable': unavailable,
        ...inventory.report(),
      }),
    );
    if (unavailable > 0) exitCode = 2;
  } catch (_) {
    stderr.writeln(
      'Bootstrap failed. Check origin, token and dashboard access.',
    );
    exitCode = 1;
  } finally {
    client.close();
  }
}
