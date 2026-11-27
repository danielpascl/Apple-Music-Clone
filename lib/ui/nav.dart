import 'package:flutter/cupertino.dart';

import '../models/artist.dart';
import '../models/collection.dart';
import 'apple_theme.dart';
import 'screens/artist_screen.dart';
import 'screens/collection_screen.dart';
import 'screens/podcast_screen.dart';

/// Pushes the detail screen for a [Collection] onto the current tab navigator.
///
/// Podcast cards carry a `podcast:` prefix because a channel and a show resolve
/// through different endpoints, so they are routed here rather than in every
/// shelf that can show one.
Future<void> openCollection(BuildContext context, Collection collection) {
  if (collection.id.startsWith('podcast:')) {
    return openPodcast(context, collection);
  }
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => CollectionScreen(collection: collection),
    ),
  );
}

/// Pushes the artist page for [artist] onto the current tab navigator.
Future<void> openArtist(BuildContext context, Artist artist) {
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(builder: (_) => ArtistScreen(artist: artist)),
  );
}

/// Centered empty / error state with an optional retry.
class StateMessage extends StatelessWidget {
  const StateMessage({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.onRetry,
    this.retryLabel = 'Try Again',
    this.compact = false,
  });

  final String title;
  final String? message;
  final IconData? icon;
  final VoidCallback? onRetry;
  final String retryLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: compact ? 32 : 44,
            color: AppleColors.tertiaryLabelOf(context),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppleText.headline(context),
        ),
        if (message != null) ...[
          const SizedBox(height: 6),
          Text(
            message!,
            textAlign: TextAlign.center,
            style: AppleText.footnote(context),
          ),
        ],
        if (onRetry != null) ...[
          const SizedBox(height: 16),
          CupertinoButton.filled(
            borderRadius: BorderRadius.circular(20),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
            onPressed: onRetry,
            child: Text(retryLabel, style: const TextStyle(fontSize: 15)),
          ),
        ],
      ],
    );

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 36,
          vertical: compact ? 24 : 48,
        ),
        child: content,
      ),
    );
  }
}

/// Thin 0.5 px hairline used between rows.
class Hairline extends StatelessWidget {
  const Hairline({super.key, this.indent = 0});

  final double indent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent),
    child: Container(height: 0.5, color: AppleColors.separatorOf(context)),
  );
}
