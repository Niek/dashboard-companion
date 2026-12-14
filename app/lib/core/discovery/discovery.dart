import 'dart:async';

import 'package:flutter/services.dart';

import '../client/endpoint.dart';

typedef Server = ({String name, String origin, String version});

class Discovery {
  static const channel = MethodChannel('dashboard/discovery');

  static List<Server> parse(List entries) {
    final seen = <String>{};
    final servers = <Server>[];
    for (final row in entries.cast<Map>()) {
      // One announcement represents one server. Prefer its public HTTPS
      // origin for sign-in so the local route can be verified afterwards.
      String? origin;
      for (final url in [row['external'], row['url']].whereType<String>()) {
        try {
          socketEndpoint(url, allowLocalHttp: true);
          final uri = Uri.parse(url.trim());
          origin = uri.origin;
          if (uri.isScheme('https')) break;
        } on FormatException {
          continue;
        }
      }
      if (origin == null || !seen.add(origin)) continue;
      servers.add((
        name: row['name'] as String,
        origin: origin,
        version: row['version'] as String? ?? '',
      ));
    }
    return servers;
  }

  /// Use the resolved IP only for an announcement matching our HTTPS origin.
  Future<String?> localAddress(String primary) async {
    final result = Completer<String?>();
    channel.setMethodCallHandler((call) async {
      if (call.method != 'found' || result.isCompleted) return;
      for (final entry in (call.arguments as List).cast<Map>()) {
        final external = Uri.tryParse(entry['external'] as String? ?? '');
        if (external != null &&
            external.isScheme('https') &&
            external.hasAuthority &&
            external.origin == primary &&
            entry['url'] is String) {
          result.complete(entry['url'] as String);
          break;
        }
      }
    });
    try {
      await channel.invokeMethod<void>('start');
      return await result.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
    } finally {
      await stop();
    }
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
