import 'package:flutter/services.dart';

import '../client/endpoint.dart';

typedef Server = ({String name, String origin, String version});

class Discovery {
  static const channel = MethodChannel('dashboard/discovery');

  static List<Server> parse(List entries) {
    final seen = <String>{};
    final servers = <Server>[];
    for (final row in entries.cast<Map>()) {
      for (final url in [row['url'], row['external']].whereType<String>()) {
        try {
          socketEndpoint(url, allowLocalHttp: true);
          final origin = Uri.parse(url).origin;
          if (seen.add(origin)) {
            servers.add((
              name: row['name'] as String,
              origin: origin,
              version: row['version'] as String? ?? '',
            ));
          }
        } on FormatException {
          continue;
        }
      }
    }
    return servers;
  }

  Future<void> start(void Function(List<Server>) found) async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'found') found(parse(call.arguments as List));
    });
    await channel.invokeMethod<void>('start');
  }

  Future<void> stop() async {
    channel.setMethodCallHandler(null);
    await channel.invokeMethod<void>('stop');
  }
}
