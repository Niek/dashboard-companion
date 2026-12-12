import 'dart:io';

Uri socketEndpoint(String input, {bool allowLocalHttp = false}) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !['', '/'].contains(uri.path) ||
      !(uri.isScheme('https') ||
          (uri.isScheme('http') &&
              allowLocalHttp &&
              _localAddress(uri.host)))) {
    throw const FormatException(
      'Enter an HTTPS server origin or opt in for a local HTTP address.',
    );
  }
  return uri.replace(
    scheme: uri.isScheme('https') ? 'wss' : 'ws',
    path: '/api/websocket',
  );
}

bool _localAddress(String host) {
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    return bytes.first & 0xfe == 0xfc;
  }
  return bytes[0] == 10 ||
      (bytes[0] == 192 && bytes[1] == 168) ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32);
}

/// WebSocket.connect uses openUrl for the upgrade. A redirect must never
/// change the origin that receives the subsequent auth frame.
class UpgradeClient implements HttpClient {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    return request..followRedirects = false;
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
