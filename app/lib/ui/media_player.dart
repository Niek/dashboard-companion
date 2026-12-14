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
    final theme = Theme.of(context);
    final title = label(p.attrs['media_title']).trim();
    final artist = label(p.attrs['media_artist']).trim();
    final album = label(p.attrs['media_album_name']).trim();
    final details = [artist, album].where((s) => s.isNotEmpty).join(' · ');
    final available = !const [
      'off',
      'unavailable',
      'unknown',
    ].contains(p.state);
    final submit = send;
    Widget feature(String type) => TileFeature(
      key: ValueKey((p.id, type, client)),
      type: type,
      presenter: p,
      send: submit!,
    );
    final hasTrack =
        available &&
        (title.isNotEmpty || details.isNotEmpty || entityImage(p).isNotEmpty);
    final controls = submit != null && header != null
        ? Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            children: [
              feature('media-player-playback'),
              feature('media-player-volume-buttons'),
            ],
          )
        : null;
    // Padding, artwork, two gaps, six buttons and the gap between groups.
    const fixedWidth = 16 + 60 + 2 * 12 + 6 * 48 + 16;
    final inline =
        hasTrack &&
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
          if (hasTrack)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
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
                            client: client,
                            source: entityImage(p),
                            artwork: true,
                            cache: imageCache,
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
                            style: theme.textTheme.titleMedium,
                          ),
                        if (details.isNotEmpty)
                          Text(
                            details,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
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
