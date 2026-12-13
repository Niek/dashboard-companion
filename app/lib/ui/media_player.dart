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
    this.header,
    this.imageCache,
  });
  final EntityPresenter presenter;
  final HaClient client;
  final Send? send;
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          if (available &&
              (title.isNotEmpty ||
                  details.isNotEmpty ||
                  entityImage(p).isNotEmpty))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Flexible(
                    flex: 2,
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
                  const SizedBox(width: 8),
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
                ],
              ),
            ),
          if (submit != null && header != null)
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              children: [
                feature('media-player-playback'),
                feature('media-player-volume-buttons'),
              ],
            )
          else if (submit != null) ...[
            feature('media-player-playback'),
            feature('media-player-volume-slider'),
          ],
        ],
      ),
    );
  }
}
