import 'package:flutter/cupertino.dart';

import '../apple_theme.dart';
import '../../models/song.dart';
import 'artwork.dart';

/// A single song row in the Apple Music style.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.song,
    this.onTap,
    this.onMore,
    this.isCurrent = false,
    this.showArt = true,
    this.trailing,
    this.index,
    this.leading,
  });

  final Song song;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final bool isCurrent;
  final bool showArt;
  final Widget? trailing;

  /// Shown before the artwork/number slot, e.g. a remove button in edit mode.
  final Widget? leading;

  /// When set, shown instead of artwork (used for track numbers).
  final int? index;

  @override
  Widget build(BuildContext context) {
    final titleColor = isCurrent
        ? AppleColors.brandOf(context)
        : AppleColors.labelOf(context);

    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      pressedOpacity: 0.6,
      onPressed: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: showArt ? 6 : 9,
        ),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            if (showArt)
              AlbumArt(imageUrl: song.imageUrl, size: 48, radius: 6)
            else if (index != null)
              SizedBox(
                width: 28,
                child: Text(
                  '${index!}',
                  style: AppleText.subhead(context),
                  textAlign: TextAlign.center,
                ),
              ),
            if (showArt || index != null) const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.body(context).copyWith(
                      color: titleColor,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (song.isExplicit) ...[
                        _ExplicitBadge(
                          color: AppleColors.tertiaryLabelOf(context),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          song.artist.isEmpty ? song.album : song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppleText.footnote(context),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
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
              )
            else if (trailing == null)
              const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }
}

class _ExplicitBadge extends StatelessWidget {
  const _ExplicitBadge({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2.5),
    ),
    child: Text(
      'E',
      style: TextStyle(
        fontSize: 8,
        height: 1.1,
        fontWeight: FontWeight.w700,
        color: AppleColors.backgroundOf(context),
      ),
    ),
  );
}
