import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';

import '../apple_theme.dart';
import '../artwork_source.dart';

/// Square artwork with a graceful placeholder and a subtle shadow.
class AlbumArt extends StatelessWidget {
  const AlbumArt({
    super.key,
    required this.imageUrl,
    required this.size,
    this.radius = 8,
    this.shadow = false,
  });

  final String imageUrl;
  final double size;
  final double radius;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    // Decode at the physical pixel size actually drawn, not the source size:
    // 1280px artwork decoded for a 44px row wastes ~1.5 MB of heap per tile.
    // The floor keeps small thumbs (mini player at 38px) from grabbing a
    // blurry low-res rendition that then gets upscaled.
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0;
    final decodeAt = math.max((size * dpr).round(), 320);

    final art = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: imageUrl.isEmpty
          ? _placeholder(context)
          : _image(context, decodeAt),
    );

    final boxed = SizedBox(width: size, height: size, child: art);
    if (!shadow) return boxed;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: art,
    );
  }

  /// Covers have two sources: the catalogue's URLs and the picture embedded in
  /// a file the user imported, which is cached as a `file://` URI.
  Widget _image(BuildContext context, int decodeAt) {
    if (isFileArtwork(imageUrl)) {
      return Image.file(
        File(artworkFilePath(imageUrl)),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodeAt,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => _placeholder(context),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: size,
      height: size,
      fit: BoxFit.cover,
      memCacheWidth: decodeAt,
      maxWidthDiskCache: decodeAt,
      filterQuality: FilterQuality.medium,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, __) => _placeholder(context),
      errorWidget: (_, __, ___) => _placeholder(context),
    );
  }

  Widget _placeholder(BuildContext context) => Container(
    width: size,
    height: size,
    color: AppleColors.fillOf(context),
    alignment: Alignment.center,
    child: Icon(
      CupertinoIcons.music_note,
      size: size * 0.34,
      color: AppleColors.tertiaryLabelOf(context),
    ),
  );
}

/// Wide 16:9 artwork used by podcasts: channel banners and episode stills.
///
/// Unlike [AlbumArt] the width is the constraint and the height follows, since
/// those images are always full-bleed.
class WideArt extends StatelessWidget {
  const WideArt({
    super.key,
    required this.imageUrl,
    required this.width,
    this.radius = 10,
    this.aspectRatio = 16 / 9,
    this.fit = BoxFit.cover,
  });

  final String imageUrl;
  final double width;
  final double radius;
  final double aspectRatio;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final height = width / aspectRatio;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0;
    final decodeAt = math.max((width * dpr).round(), 320);

    final fallback = Container(
      width: width,
      height: height,
      color: AppleColors.fillOf(context),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.mic,
        size: height * 0.4,
        color: AppleColors.tertiaryLabelOf(context),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: imageUrl.isEmpty
            ? fallback
            : _image(context, decodeAt, height, fallback),
      ),
    );
  }

  Widget _image(
    BuildContext context,
    int decodeAt,
    double height,
    Widget fallback,
  ) {
    if (isFileArtwork(imageUrl)) {
      return Image.file(
        File(artworkFilePath(imageUrl)),
        width: width,
        height: height,
        fit: fit,
        cacheWidth: decodeAt,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => fallback,
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: decodeAt,
      maxWidthDiskCache: decodeAt,
      filterQuality: FilterQuality.medium,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

/// Circular avatar used for artists.
class ArtistAvatar extends StatelessWidget {
  const ArtistAvatar({super.key, required this.imageUrl, required this.size});

  final String imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0;
    final decodeAt = math.max((size * dpr).round(), 320);

    final fill = Container(
      width: size,
      height: size,
      color: AppleColors.fillOf(context),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.person_fill,
        size: size * 0.42,
        color: AppleColors.tertiaryLabelOf(context),
      ),
    );

    return ClipOval(child: imageUrl.isEmpty ? fill : _image(decodeAt, fill));
  }

  Widget _image(int decodeAt, Widget fallback) {
    if (isFileArtwork(imageUrl)) {
      return Image.file(
        File(artworkFilePath(imageUrl)),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodeAt,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => fallback,
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: size,
      height: size,
      fit: BoxFit.cover,
      memCacheWidth: decodeAt,
      maxWidthDiskCache: decodeAt,
      filterQuality: FilterQuality.medium,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}
