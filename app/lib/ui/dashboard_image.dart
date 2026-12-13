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

/// Off-screen stills share the same reservation as visible cards. Transfer
/// ownership on scroll instead of retaining the entire row and its listeners.
class DashboardImageCache {
  DashboardImageCache(this._client);
  final HaClient _client;
  final _pending = <(String, Object?), Future<Uint8List>>{};
  bool _disposed = false;
  // One eviction order across views, including while switching dashboards.
  // Cap the number of entries too, since very small icons cost few pixels.
  static final _idle = <(DashboardImageCache, String, Object?, bool), _Still>{};

  void clear() {
    _idle.removeWhere((key, still) {
      if (key.$1 != this) return false;
      still.release();
      return true;
    });
  }

  void dispose() {
    _disposed = true;
    _pending.clear();
    clear();
  }

  static void _evictOldest() => _idle.remove(_idle.keys.first)!.release();

  bool _eligible(DashboardImage card) =>
      !_disposed &&
      card.client == _client &&
      _client.canReuseImage(card.source);

  // A row can be rebuilt while its first download is still in flight.
  Future<Uint8List> _fetch(DashboardImage card) {
    if (!_eligible(card)) return card.client.loadImage(card.source);
    final key = (card.source, card.revision);
    return _pending.putIfAbsent(
      key,
      () => _client.loadImage(card.source).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  _Still? _take(DashboardImage card) {
    final key = (this, card.source, card.revision, card.artwork);
    final still = _idle.remove(key);
    if (still == null || _eligible(card)) return still;
    still.release();
    return null;
  }

  void _keep(DashboardImage card, _Still still) {
    if (!_eligible(card)) {
      still.release();
      return;
    }
    final key = (this, card.source, card.revision, card.artwork);
    _idle.remove(key)?.release();
    _idle[key] = still;
    if (_idle.length > 32) _evictOldest();
  }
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
  // A row restored mid-refresh can show this frame and resume the request.
  bool needsRefresh = false;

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
          // Reclaim off-screen pictures before reducing visible resolution.
          final extra = artwork || zoom
              ? 0
              : min(bytes.length, size(full) - size(scale));
          final needed = (size(scale) + extra) * (zoom ? 1 : 2);
          while (_free < needed && DashboardImageCache._idle.isNotEmpty) {
            DashboardImageCache._evictOldest();
          }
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
    this.cache,
    this.artwork = false,
    this.snapshot = false,
    this.tapToZoom = true,
    this.fit = BoxFit.contain,
  });

  final HaClient client;
  final String source;
  final Object? revision;
  final DashboardImageCache? cache;
  final bool artwork, tapToZoom, snapshot;
  final BoxFit fit;

  @override
  State<DashboardImage> createState() => _DashboardImageState();
}

class _DashboardImageState extends State<DashboardImage> {
  _Still? still;
  int generation = 0;
  bool failed = false;
  bool get refreshing => still?.needsRefresh == true && !failed;

  @override
  void initState() {
    super.initState();
    still = widget.cache?._take(widget);
    if (still?.needsRefresh ?? true) _load();
  }

  @override
  void didUpdateWidget(DashboardImage old) {
    super.didUpdateWidget(old);
    if (widget.client != old.client ||
        widget.source != old.source ||
        widget.artwork != old.artwork) {
      // Only a refresh of the same image may keep the previous frame.
      still?.release();
      still = null;
      _load();
    } else if (widget.revision != old.revision) {
      _load();
    }
  }

  Future<void> _load() async {
    final ticket = ++generation;
    still?.needsRefresh = true;
    failed = widget.source.isEmpty || dynamicValue(widget.source);
    if (failed) return;
    try {
      final bytes =
          await (widget.cache?._fetch(widget) ??
              widget.client.loadImage(widget.source));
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
      setState(() {
        still?.release();
        still = decoded;
      });
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    final current = still;
    final cache = widget.cache;
    if (current != null && cache != null) {
      cache._keep(widget, current);
    } else {
      current?.release();
    }
    super.dispose();
  }

  void _refresh() {
    if (refreshing) return;
    setState(() {
      _load();
    });
  }

  Widget _refreshButton() {
    if (refreshing) {
      return const IconButton.filledTonal(
        tooltip: 'Refreshing snapshot…',
        onPressed: null,
        icon: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return IconButton.filledTonal(
      tooltip: failed ? 'Refresh failed. Retry' : 'Refresh snapshot',
      onPressed: _refresh,
      icon: Icon(failed ? Icons.broken_image_outlined : Icons.refresh),
    );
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
                  if ((widget.snapshot || failed) && !widget.client.closed)
                    Align(
                      alignment: Alignment.topLeft,
                      child: _refreshButton(),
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
