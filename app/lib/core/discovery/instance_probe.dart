import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Ask this IP directly for HA's discovery record. A matching UUID guards
/// against private address reuse. It is not a substitute for TLS.
class InstanceProbe {
  static const _port = 5353;
  static final _id = RegExp(r'^[0-9a-f]{32}$');

  static Future<String?> lookup(InternetAddress peer, String external) async {
    final id = Random.secure().nextInt(65536);
    final query = Uint8List.fromList([
      id >> 8,
      id & 255,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      for (final part in ['_home-assistant', '_tcp', 'local']) ...[
        part.length,
        ...part.codeUnits,
      ],
      0,
      0,
      12,
      0,
      1,
    ]);
    final socket = await RawDatagramSocket.bind(
      peer.type == InternetAddressType.IPv4
          ? InternetAddress.anyIPv4
          : InternetAddress.anyIPv6,
      0,
    );
    final result = Completer<String?>();
    void send() {
      try {
        socket.send(query, peer, _port);
      } on SocketException {
        if (!result.isCompleted) result.complete(null);
      }
    }

    final retries = [
      for (final ms in [100, 300]) Timer(Duration(milliseconds: ms), send),
    ];
    try {
      socket.writeEventsEnabled = false;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read || result.isCompleted) return;
          final packet = socket.receive();
          if (packet == null ||
              packet.address != peer ||
              packet.port != _port) {
            return;
          }
          final uuid = parse(packet.data, id, external);
          if (uuid != null) result.complete(uuid);
        },
        onError: (Object _) {
          if (!result.isCompleted) result.complete(null);
        },
      );
      send();
      return await result.future.timeout(
        const Duration(milliseconds: 800),
        onTimeout: () => null,
      );
    } finally {
      for (final timer in retries) {
        timer.cancel();
      }
      socket.close();
    }
  }

  /// Legacy unicast replies echo the transaction ID. Only accept complete
  /// length-prefixed strings from one TXT record, never arbitrary packet bytes.
  static String? parse(Uint8List bytes, int id, String external) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 12 || data.getUint16(0) != id || bytes[2] & 0x80 == 0) {
      return null;
    }
    var at = 12;
    bool skipName() {
      while (at < bytes.length) {
        final size = bytes[at++];
        if (size == 0) return true;
        if (size & 0xc0 == 0xc0) return ++at <= bytes.length;
        if (size > 63) return false;
        at += size;
      }
      return false;
    }

    for (var i = 0; i < data.getUint16(4); i++) {
      if (!skipName()) return null;
      at += 4;
    }
    final count = data.getUint16(6) + data.getUint16(8) + data.getUint16(10);
    for (var i = 0; i < count; i++) {
      if (!skipName() || at + 10 > bytes.length) return null;
      final type = data.getUint16(at);
      final size = data.getUint16(at + 8);
      at += 10;
      final end = at + size;
      if (end > bytes.length) return null;
      if (type != 16) {
        at = end;
        continue;
      }
      String? uuid;
      var matches = false;
      while (at < end) {
        final length = bytes[at++];
        if (at + length > end) return null;
        final field = utf8.decode(
          bytes.sublist(at, at + length),
          allowMalformed: true,
        );
        at += length;
        if (field.startsWith('uuid=')) uuid = field.substring(5);
        if (field == 'external_url=$external' ||
            field == 'external_url=$external/') {
          matches = true;
        }
      }
      if (matches && uuid != null && _id.hasMatch(uuid)) return uuid;
    }
    return null;
  }
}
