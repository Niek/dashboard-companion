import 'dart:convert';
import 'dart:io';

import 'package:dashboard_companion/core/models/entity.dart';
import 'package:dashboard_companion/lovelace/inventory.dart';

Future<void> main(List<String> args) async {
  final inventory = Inventory();
  try {
    for (final file in args.isEmpty ? ['-'] : args) {
      final source = file == '-'
          ? await stdin.transform(utf8.decoder).join()
          : await File(file).readAsString();
      final input = jsonDecode(source);
      for (final item in input is List ? input : [input]) {
        inventory.add(item as Json);
      }
    }
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert(inventory.report()),
    );
  } catch (_) {
    stderr.writeln(
      'Could not read dashboard JSON. Pass config files or a JSON array on stdin.',
    );
    exitCode = 1;
  }
}
