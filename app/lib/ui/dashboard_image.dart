import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/client/ha_client.dart';
import '../lovelace/action_runner.dart';
import '../lovelace/card_normalizer.dart';
import '../lovelace/entity_presenter.dart';

String entityImage(EntityPresenter p) {
  if (p.state == 'unavailable') return '';
  final source = label(
    p.attrs['entity_picture_local'],
    label(p.attrs['entity_picture']),
  );
  if (source.isNotEmpty) return source;
  return switch (p.domain) {
    'camera' || 'image' => '/api/${p.domain}_proxy/${p.id}',
    _ => '',
  };
}

/// Share a budget across mounted cards, artwork, decodes in progress and zoom.
/// Count RGBA pixels and any encoded data kept for zoom, not network buffers
/// or the platform decoder's temporary allocations.
class _Still {
  _Still(this.image, this.original, this.cost);
  final ui.Image image;
  final Uint8List? original;
  final int cost;
  int owners = 1;

  static int _free = 24 * 1024 * 1024;

  void release() {
    if (--owners == 0) {
      image.dispose();
      _free += cost;
    }
  }

  static Future<_Still> decode(
    Uint8List bytes, {
    required int width,
    bool artwork = false,
    bool zoom = false,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    int reserved = 0;
    Uint8List? original;
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          if (w * h > 40000000) throw const FormatException();
          final full = min(1.0, (artwork ? 192 : 1280) / max(w, h));
          var scale = min(full, width / w);
          int size(double factor) =>
              max<int>(1, (w * factor).round()) *
              max<int>(1, (h * factor).round()) *
              4;
          // Leave headroom for other cards. Under pressure prefer a smaller
          // still to evicting a visible image or fetching a new camera frame.
          final allowance = zoom ? _free : _free ~/ 2;
          if (!artwork && !zoom && scale < full) {
            if (size(scale) + bytes.length < min(size(full), allowance)) {
              original = bytes;
            } else if (size(full) <= allowance) {
              scale = full;
            }
          }
          if (size(scale) > allowance) {
            scale = sqrt(allowance / (4 * w * h));
          }
          reserved = size(scale) + (original?.length ?? 0);
          if (reserved > _free) {
            reserved = 0;
            throw const FormatException();
          }
          _free -= reserved;
          return ui.TargetImageSize(
            width: max<int>(1, (w * scale).round()),
            height: max<int>(1, (h * scale).round()),
          );
        },
      );
      try {
        final frame = await codec.getNextFrame();
        return _Still(frame.image, original, reserved);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      _free += reserved;
      rethrow;
    }
  }
}

/// Decode one bounded frame per mounted card, outside Flutter's global
/// image cache. No signed URLs or picture data survive in a disk cache.
class DashboardImage extends StatefulWidget {
  const DashboardImage({
    super.key,
    required this.client,
    required this.source,
    this.revision,
    this.artwork = false,
    this.snapshot = false,
    this.tapToZoom = true,
    this.fit = BoxFit.contain,
  });

  final HaClient client;
  final String source;
  final Object? revision;
  final bool artwork, tapToZoom, snapshot;
  final BoxFit fit;

  @override
  State<DashboardImage> createState() => _DashboardImageState();
}

class _DashboardImageState extends State<DashboardImage> {
  _Still? still;
  int generation = 0;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DashboardImage old) {
    super.didUpdateWidget(old);
    if (widget.client != old.client ||
        widget.source != old.source ||
        widget.revision != old.revision ||
        widget.artwork != old.artwork) {
      _load();
    }
  }

  Future<void> _load() async {
    final ticket = ++generation;
    still?.release();
    still = null;
    failed = widget.source.isEmpty || dynamicValue(widget.source);
    if (failed) return;
    try {
      final bytes = await widget.client.loadImage(widget.source);
      if (!mounted || ticket != generation) return;
      // The asynchronous response arrives after the card's first layout.
      final width = (context.size!.width * View.of(context).devicePixelRatio)
          .ceil();
      final decoded = await _Still.decode(
        bytes,
        width: max(1, width),
        artwork: widget.artwork,
      );
      if (!mounted || ticket != generation) {
        decoded.release();
        return;
      }
      setState(() => still = decoded);
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    still?.release();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      _load();
    });
  }

  void _zoom() {
    final current = still;
    if (current == null) return;
    // Pin the exact still until the reverse transition finishes.
    current.owners++;
    final snapshot = ValueNotifier(current.image);
    _Still? detail;
    var closed = false;
    final bytes = current.original;
    if (bytes != null) {
      _Still.decode(bytes, width: 1280, zoom: true).then(
        (large) {
          if (closed || large.image.width <= current.image.width) {
            large.release();
          } else {
            detail = large;
            snapshot.value = large.image;
          }
        },
        onError: (Object _) {
          // The preview remains usable if the larger decode fails.
        },
      );
    }
    final route = DialogRoute<void>(
      context: context,
      useSafeArea: false,
      builder: (context) => Material(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              maxScale: 6,
              child: ValueListenableBuilder(
                valueListenable: snapshot,
                builder: (_, image, _) =>
                    RawImage(image: image, fit: BoxFit.contain),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: IconButton.filledTonal(
                  tooltip: 'Close image',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Navigator.of(context).push(route);
    route.completed.whenComplete(() {
      closed = true;
      snapshot.dispose();
      detail?.release();
      current.release();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final current = still?.image;
    if (widget.artwork) {
      return current == null
          ? ColoredBox(
              color: colors.secondaryContainer,
              child: Icon(Icons.music_note, color: colors.onSecondaryContainer),
            )
          : RawImage(image: current, fit: BoxFit.cover);
    }
    final ratio = current == null ? 16 / 9 : current.width / current.height;
    return AspectRatio(
      aspectRatio: ratio.clamp(.75, 2.5),
      child: ColoredBox(
        color: colors.surfaceContainerHigh,
        child: current == null
            ? Center(
                child: failed
                    ? IconButton(
                        tooltip: 'Image unavailable. Retry',
                        onPressed: _refresh,
                        icon: const Icon(Icons.broken_image_outlined),
                      )
                    : const Icon(Icons.image_outlined),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  InkWell(
                    onTap: widget.tapToZoom ? _zoom : null,
                    child: RawImage(image: current, fit: widget.fit),
                  ),
                  if (widget.snapshot && !widget.client.closed)
                    Align(
                      alignment: Alignment.topLeft,
                      child: IconButton.filledTonal(
                        tooltip: 'Refresh snapshot',
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                    ),
                  Align(
                    alignment: Alignment.topRight,
                    child: IconButton.filledTonal(
                      tooltip: 'View image',
                      onPressed: _zoom,
                      icon: const Icon(Icons.fullscreen),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
