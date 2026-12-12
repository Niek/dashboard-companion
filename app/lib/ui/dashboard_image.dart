import 'dart:math';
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
  ui.Image? image;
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
    image?.dispose();
    image = null;
    failed = widget.source.isEmpty || dynamicValue(widget.source);
    if (failed) return;
    try {
      final bytes = await widget.client.loadImage(widget.source);
      if (!mounted || ticket != generation) return;
      final limit = widget.artwork ? 192 : 1280;
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          if (w * h > 40000000) throw const FormatException();
          return w > h
              ? ui.TargetImageSize(width: min(w, limit))
              : ui.TargetImageSize(height: min(h, limit));
        },
      );
      try {
        final frame = await codec.getNextFrame();
        if (!mounted || ticket != generation) {
          frame.image.dispose();
          return;
        }
        setState(() => image = frame.image);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    image?.dispose();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      _load();
    });
  }

  void _zoom() {
    final current = image;
    if (current == null) return;
    // Keep the exact still that was tapped, even if the source changes.
    final snapshot = current.clone();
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
              child: RawImage(image: snapshot, fit: BoxFit.contain),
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
    route.completed.whenComplete(snapshot.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final current = image;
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
