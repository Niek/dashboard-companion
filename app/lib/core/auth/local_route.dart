import 'dart:io';

import '../client/endpoint.dart';
import '../discovery/discovery.dart';
import '../discovery/instance_probe.dart';
import '../models/entity.dart';

/// An alternate learned during sign-in, scoped to the HTTPS account. Never
/// replace the sign-in origin with an address from a discovery announcement.
class LocalRoute {
  LocalRoute(this.origin, this.primary, this.instanceId);
  final String origin;
  final String primary;
  final String? instanceId;
  bool get cleartext => origin.startsWith('http:');

  static String? _candidate(Object? value, String primary) {
    if (value is! String) return null;
    try {
      socketEndpoint(value, allowLocalHttp: true);
      final origin = Uri.parse(value.trim()).origin;
      return origin == primary ? null : origin;
    } on FormatException {
      return null;
    }
  }

  static Future<LocalRoute?> lookup(
    String primary,
    Json config,
    Discovery discovery,
  ) async {
    if (!primary.startsWith('https:')) return null;
    try {
      final internal = config['internal_url'];
      var origin = _candidate(internal, primary);
      if (origin == null &&
          (internal == null ||
              internal == '' ||
              (internal is String &&
                  Uri.tryParse(internal)?.host.endsWith('.local') == true))) {
        final resolved = await discovery.localAddress(primary);
        origin = _candidate(resolved, primary);
        // Discovery alone cannot authorise an arbitrary second HTTPS server.
        if (origin == null || !origin.startsWith('http:')) return null;
      }
      if (origin == null) return null;
      if (origin.startsWith('https:')) return LocalRoute(origin, primary, null);
      final id = await InstanceProbe.lookup(
        InternetAddress(Uri.parse(origin).host),
        primary,
      );
      return id == null ? null : LocalRoute(origin, primary, id);
    } on Exception {
      // Discovery and local network access are optional.
      return null;
    }
  }

  Future<String?> probe() =>
      InstanceProbe.lookup(InternetAddress(Uri.parse(origin).host), primary);

  Future<bool> matches() async {
    if (!cleartext) return true;
    if (instanceId == null) return false;
    return await probe() == instanceId;
  }

  Json toJson() => {'origin': origin, 'instanceId': instanceId};

  static LocalRoute? restore(Json data, String primary) {
    final origin = _candidate(data['origin'], primary);
    final id = data['instanceId'];
    if (origin == null ||
        (origin.startsWith('http:') && (id is! String || id.isEmpty))) {
      return null;
    }
    return LocalRoute(origin, primary, id is String ? id : null);
  }
}
