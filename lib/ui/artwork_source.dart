import 'dart:io';

import 'package:flutter/painting.dart';

/// Artwork in Aria is a plain `String` on [Song.imageUrl], so the same field has
/// to carry both a remote URL and a cover that was pulled out of a local file.
/// Imported files store their embedded picture as a `file://` URI; everything
/// that draws artwork funnels the string through here instead of assuming it is
/// a network address.
const _fileScheme = 'file://';

bool isFileArtwork(String url) => url.startsWith(_fileScheme);

/// Absolute path behind a `file://` artwork URI. Other strings pass through.
String artworkFilePath(String url) =>
    isFileArtwork(url) ? Uri.parse(url).toFilePath() : url;

/// The provider for [url], or null when there is no artwork at all.
ImageProvider? artworkImageProvider(String url) {
  if (url.isEmpty) return null;
  if (isFileArtwork(url)) return FileImage(File(artworkFilePath(url)));
  return NetworkImage(url);
}
