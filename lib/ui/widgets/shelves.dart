import 'package:flutter/cupertino.dart';

import '../../models/artist.dart';
import '../../models/collection.dart';
import '../apple_theme.dart';
import 'artwork.dart';
import 'station_cover.dart';

/// "Section Title" + optional trailing action, as used above every shelf.
class ShelfHeader extends StatelessWidget {
  const ShelfHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onSeeAll,
    this.padding = const EdgeInsets.fromLTRB(16, 22, 16, 10),
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onSeeAll;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppleText.title2(context)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.footnote(context),
                  ),
                ],
              ],
            ),
          ),
          if (onSeeAll != null)
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              pressedOpacity: 0.4,
              onPressed: onSeeAll,
              child: Text(
                'See All',
                style: AppleText.subhead(context).copyWith(
                  color: AppleColors.brandOf(context),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Horizontally scrolling shelf of album / playlist cards.
class CollectionShelf extends StatelessWidget {
  const CollectionShelf({
    super.key,
    required this.items,
    required this.onTap,
    this.cardSize = 155,
    this.title,
    this.onSeeAll,
    this.showSubtitle = true,
  });

  final List<Collection> items;
  final void Function(Collection) onTap;
  final double cardSize;
  final String? title;
  final VoidCallback? onSeeAll;
  final bool showSubtitle;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ShelfHeader(title: title!, onSeeAll: onSeeAll),
        SizedBox(
          height: cardSize + (showSubtitle ? 46 : 12),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, i) => CollectionCard(
              collection: items[i],
              size: cardSize,
              onTap: () => onTap(items[i]),
              showSubtitle: showSubtitle,
            ),
          ),
        ),
      ],
    );
  }
}

class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.collection,
    required this.size,
    this.onTap,
    this.showSubtitle = true,
    this.radius = 9,
  });

  final Collection collection;
  final double size;
  final VoidCallback? onTap;
  final bool showSubtitle;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (collection.kind == CollectionKind.station &&
                collection.imageUrl.isEmpty)
              StationCover(size: size, radius: radius)
            else
              AlbumArt(
                imageUrl: collection.imageUrl,
                size: size,
                radius: radius,
              ),
            if (showSubtitle) ...[
              const SizedBox(height: 7),
              Text(
                collection.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppleText.footnote(
                  context,
                ).copyWith(color: AppleColors.labelOf(context), height: 1.25),
              ),
              const SizedBox(height: 1),
              Text(
                collection.subtitle.isEmpty
                    ? _fallbackSubtitle(collection)
                    : collection.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppleText.caption(context).copyWith(height: 1.25),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _fallbackSubtitle(Collection c) => switch (c.kind) {
    CollectionKind.album => 'Album',
    CollectionKind.chart => 'Chart',
    CollectionKind.station => 'Station',
    CollectionKind.playlist => 'Playlist',
    CollectionKind.video => 'Video',
  };
}

/// Circular artist card.
class ArtistShelf extends StatelessWidget {
  const ArtistShelf({
    super.key,
    required this.artists,
    required this.onTap,
    this.title,
    this.size = 128,
  });

  final List<Artist> artists;
  final void Function(Artist) onTap;
  final String? title;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (artists.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ShelfHeader(title: title!),
        SizedBox(
          height: size + 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: artists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, i) {
              final artist = artists[i];
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(artist),
                child: SizedBox(
                  width: size,
                  child: Column(
                    children: [
                      ArtistAvatar(imageUrl: artist.imageUrl, size: size),
                      const SizedBox(height: 7),
                      Text(
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppleText.footnote(
                          context,
                        ).copyWith(color: AppleColors.labelOf(context)),
                      ),
                      Text('Artist', style: AppleText.caption(context)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Large promo tile (used for the "Top Picks" style hero rows).
class FeatureCard extends StatelessWidget {
  const FeatureCard({
    super.key,
    required this.collection,
    this.width = 300,
    this.onTap,
  });

  final Collection collection;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1.25,
              child: AlbumArt(
                imageUrl: collection.imageUrl,
                size: width,
                radius: 12,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              collection.subtitle.isEmpty
                  ? 'FEATURED'
                  : collection.subtitle.toUpperCase(),
              style: AppleText.caption2(
                context,
              ).copyWith(letterSpacing: 0.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              collection.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppleText.headline(context),
            ),
          ],
        ),
      ),
    );
  }
}
