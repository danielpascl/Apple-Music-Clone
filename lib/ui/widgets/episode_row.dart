import 'package:flutter/cupertino.dart';

import '../../models/podcast.dart';
import '../apple_theme.dart';
import 'artwork.dart';

/// A podcast episode: a wide 16:9 still, the title, and the date/duration.
///
/// Episodes are much longer than songs and usually have a descriptive title, so
/// they get their own row instead of [TrackRow]'s 48 px square.
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.episode,
    this.onTap,
    this.onMore,
    this.isCurrent = false,
  });

  final PodcastEpisode episode;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final titleColor = isCurrent
        ? AppleColors.brandOf(context)
        : AppleColors.labelOf(context);
    final meta = [
      if (episode.date.isNotEmpty) episode.date,
      if (episode.song.duration > Duration.zero)
        _duration(episode.song.duration),
    ].join(' · ');

    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      pressedOpacity: 0.6,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WideArt(imageUrl: episode.song.imageUrl, width: 118, radius: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    episode.song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.body(context).copyWith(
                      color: titleColor,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(meta, style: AppleText.footnote(context)),
                  ],
                  if (episode.song.artist.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      episode.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppleText.caption(context),
                    ),
                  ],
                ],
              ),
            ),
            if (onMore != null)
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(32, 32),
                pressedOpacity: 0.4,
                onPressed: onMore,
                child: Icon(
                  CupertinoIcons.ellipsis,
                  size: 18,
                  color: AppleColors.tertiaryLabelOf(context),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// `9 min 6 sec` for short episodes, `1 hr 12 min` past the hour.
  static String _duration(Duration d) {
    if (d.inHours > 0) {
      return '${d.inHours} hr ${d.inMinutes.remainder(60)} min';
    }
    if (d.inMinutes > 0) return '${d.inMinutes} min';
    return '${d.inSeconds} sec';
  }
}
