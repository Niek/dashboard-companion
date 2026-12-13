import 'dart:io';
import 'dart:typed_data';

/// Only fetch still images from the authenticated server. In particular,
/// dashboard content must never turn sign_path into an arbitrary GET.
class DashboardImages {
  DashboardImages(this.origin, this.resolve, this.visible);

  final Uri origin;
  final Future<String> Function(String source) resolve;
  final bool Function(String id) visible;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 4;
  static const _limit = 8 * 1024 * 1024;
  static final _proxy = RegExp(
    r'^/api/(camera|image|media_player)_proxy/([a-z0-9_]+\.[a-z0-9_]+)$',
  );

  void close() => _http.close(force: true);

  Uri _checked(String source) {
    final uri = origin.resolve(source);
    if (!uri.isScheme(origin.scheme) ||
        uri.origin != origin.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.pathSegments.any((s) => s.contains('/') || s.contains('\\'))) {
      throw const FormatException();
    }
    final proxy = _proxy.firstMatch(uri.path);
    if (proxy != null) {
      final id = proxy[2]!;
      if (!id.startsWith('${proxy[1]}.') || !visible(id)) {
        throw const FormatException();
      }
    } else if (!uri.path.startsWith('/local/') &&
        !uri.path.startsWith('/media/') &&
        !uri.path.startsWith('/api/image/serve/')) {
      throw const FormatException();
    }
    return uri;
  }

  // Recheck permissions before reusing an already fetched still.
  bool canReuse(String source) {
    if (source.startsWith('media-source://')) return true;
    try {
      _checked(source);
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<Uint8List> load(String source) async {
    if (source.startsWith('media-source://')) {
      source = await resolve(source);
    }
    var uri = _checked(source);
    if (!uri.path.startsWith('/local/') &&
        !uri.queryParameters.containsKey('authSig') &&
        !uri.queryParameters.containsKey('token')) {
      final path = uri.toString().substring(uri.origin.length);
      final signed = _checked(await resolve(path));
      if (signed.path != uri.path) throw const FormatException();
      uri = signed;
    }
    final request = await _http.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 12));
    final bytes = BytesBuilder(copy: false);
    final mime = response.headers.contentType?.mimeType;
    if (response.statusCode != HttpStatus.ok ||
        response.contentLength > _limit ||
        !(mime?.startsWith('image/') ?? false)) {
      await response.listen(null).cancel();
      throw const FormatException();
    }
    await for (final part in response.timeout(const Duration(seconds: 8))) {
      if (bytes.length + part.length > _limit) throw const FormatException();
      bytes.add(part);
    }
    return bytes.takeBytes();
  }
}
