import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/client/ha_client.dart';
import '../lovelace/card_normalizer.dart';
import '../lovelace/entity_presenter.dart';
import 'dashboard_image.dart';
import 'tile_features.dart';

class MediaPlayer extends StatelessWidget {
  const MediaPlayer({
    super.key,
    required this.presenter,
    required this.client,
    required this.send,
    this.tileWidth,
    this.header,
    this.imageCache,
  });
  final EntityPresenter presenter;
  final HaClient client;
  final Send? send;
  final double? tileWidth;
  final Widget? header;
  final DashboardImageCache? imageCache;

  @override
  Widget build(BuildContext context) {
    final p = presenter;
    final submit = send;
    Widget feature(String type) => TileFeature(
      key: ValueKey((p.id, type, client)),
      type: type,
      presenter: p,
      send: submit!,
    );
    // Keep the track slot even when a player drops its metadata on pause.
    final available = !const [
      'off',
      'unavailable',
      'unknown',
      'standby',
    ].contains(p.state);
    // Reserve room for each group even if skip or volume support changes.
    // Only the live features decide which actions can be shown.
    const groupWidth = 3 * 48.0;
    Widget group(String type) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: groupWidth, minHeight: 48),
      child: feature(type),
    );
    final controls = available && submit != null && header != null
        ? Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            children: [
              group('media-player-playback'),
              group('media-player-volume-buttons'),
            ],
          )
        : null;
    // Padding, artwork, two gaps, six buttons and the gap between groups.
    const fixedWidth = 16 + 60 + 2 * 12 + 2 * groupWidth + 16;
    final inline =
        controls != null &&
        (tileWidth ?? 0) >=
            fixedWidth + 9 * MediaQuery.textScalerOf(context).scale(16);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          if (available)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: RepaintBoundary(
                      child: _TrackInfo(
                        key: ValueKey((p.id, client)),
                        presenter: p,
                        client: client,
                        imageCache: imageCache,
                        inline: inline,
                      ),
                    ),
                  ),
                  if (inline) ...[const SizedBox(width: 12), controls],
                ],
              ),
            ),
          if (controls != null && !inline) controls,
          if (submit != null && header == null) ...[
            feature('media-player-playback'),
            feature('media-player-volume-slider'),
          ],
        ],
      ),
    );
  }
}

typedef _Track = ({
  String title,
  String artist,
  String album,
  String image,
  String id,
});

class _TrackInfo extends StatefulWidget {
  const _TrackInfo({
    super.key,
    required this.presenter,
    required this.client,
    required this.imageCache,
    required this.inline,
  });
  final EntityPresenter presenter;
  final HaClient client;
  final DashboardImageCache? imageCache;
  final bool inline;

  _Track get track {
    final p = presenter;
    return (
      title: label(p.attrs['media_title']).trim(),
      artist: label(p.attrs['media_artist']).trim(),
      album: label(p.attrs['media_album_name']).trim(),
      image: entityImage(p),
      id: label(p.attrs['media_content_id']),
    );
  }

  @override
  State<_TrackInfo> createState() => _TrackInfoState();
}

class _TrackInfoState extends State<_TrackInfo> {
  late _Track track = widget.track;
  Timer? pending;

  @override
  void didUpdateWidget(_TrackInfo oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.track;
    final state = widget.presenter.state;
    final changedId =
        next.id.isNotEmpty && track.id.isNotEmpty && next.id != track.id;
    final changedTitle = next.title.isNotEmpty && next.title != track.title;
    final interrupted =
        track.title.isNotEmpty && next.title.isEmpty ||
        track.artist.isNotEmpty && next.artist.isEmpty ||
        track.album.isNotEmpty && next.album.isEmpty ||
        track.image.isNotEmpty && next.image != track.image;
    // Integrations can briefly publish an empty track or a source label
    // between playback states. Never mix fields from different updates.
    if (next != track &&
        !changedId &&
        (state == 'buffering' ||
            state == 'idle' ||
            !changedTitle && interrupted)) {
      pending ??= Timer(const Duration(milliseconds: 1500), () {
        pending = null;
        setState(() => track = widget.track);
      });
      return;
    }
    pending?.cancel();
    pending = null;
    track = next;
  }

  @override
  void dispose() {
    pending?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      track.artist,
      track.album,
    ].where((s) => s.isNotEmpty).join(' · ');
    final title = track.title.isEmpty && details.isEmpty
        ? 'No track information'
        : track.title;
    final inline = widget.inline;
    final scaler = MediaQuery.textScalerOf(context);
    // Reserve two lines each for title and details, including scaled text.
    const height = 1.25;
    final titleStyle = theme.textTheme.titleMedium!.copyWith(height: height);
    final detailStyle = theme.textTheme.bodySmall!.copyWith(
      height: height,
      color: theme.colorScheme.onSurfaceVariant,
    );
    double line(TextStyle style) =>
        (scaler.scale(style.fontSize!) * height).ceilToDouble();
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 2 * (line(titleStyle) + line(detailStyle)),
      ),
      child: Row(
        children: [
          Flexible(
            flex: inline ? 0 : 2,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 60),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: DashboardImage(
                    client: widget.client,
                    source: track.image,
                    artwork: true,
                    cache: widget.imageCache,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: inline ? 12 : 8),
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title.isNotEmpty)
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: detailStyle,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
