import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import 'local_library.dart';

/// Opens the platform's file chooser and returns the picked paths.
///
/// Injectable so the import flow can be driven from a widget test without a
/// real picker.
typedef AudioPathPicker = Future<List<String>?> Function();

/// Reads tags for the audio file at [path].
///
/// Runs on a background isolate — `readMetadata` is synchronous blocking IO, and
/// a batch of a few hundred files would jank the UI for seconds otherwise.
typedef AudioTagReader = Future<Map<String, Object?>?> Function(String path);

/// Reads tags for every picked file, caches embedded covers, and turns the lot
/// into [LocalTrack]s ready for [LocalLibrary.addAll].
class LocalImporter {
  LocalImporter({
    AudioPathPicker? picker,
    AudioTagReader? reader,
    Future<Directory> Function()? artworkDirectory,
  }) : _picker = picker ?? _platformPicker,
       _reader = reader ?? _isolateReader,
       _artworkDirectory = artworkDirectory ?? _defaultArtworkDirectory;

  final AudioPathPicker _picker;
  final AudioTagReader _reader;
  final Future<Directory> Function() _artworkDirectory;

  /// Null means the user backed out of the chooser.
  Future<List<String>?> pickAudioFiles() => _picker();

  Future<LocalImportOutcome> read(
    List<String> paths, {
    void Function(int done, int total)? onProgress,
  }) async {
    final tracks = <LocalTrack>[];
    final skipped = <String>[];
    Directory? artworkDir;
    // Resolved on first use: a batch of tagless files should not create an
    // artwork directory it will never write to.
    Future<Directory> artworkDirectory() async =>
        artworkDir ??= await _artworkDirectory();
    var done = 0;
    for (final path in paths) {
      final name = fileNameOf(path);
      final tags = await _reader(path);
      if (tags == null) {
        skipped.add(name);
      } else {
        try {
          final song = await _buildSong(
            path: path,
            tags: tags,
            artworkDirectory: artworkDirectory,
          );
          tracks.add(
            LocalTrack(
              song: song,
              path: path,
              addedAt: DateTime.now().millisecondsSinceEpoch + done,
            ),
          );
        } catch (_) {
          skipped.add(name);
        }
      }
      done++;
      onProgress?.call(done, paths.length);
    }
    return LocalImportOutcome(tracks: tracks, skipped: skipped);
  }

  Future<Song> _buildSong({
    required String path,
    required Map<String, Object?> tags,
    required Future<Directory> Function() artworkDirectory,
  }) async {
    final name = fileNameOf(path);
    final stem = stemOf(name);
    final id = 'local:${fnv1a(path).toRadixString(16)}';

    final title = _str(tags['title']) ?? _fallbackTitle(stem);
    final artist = _str(tags['artist']) ?? 'Unknown Artist';
    final album = _str(tags['album']) ?? 'Unknown Album';
    final year = tags['year'] as int?;

    final image = await _writeCover(
      id: id,
      bytes: tags['picture'] as Uint8List?,
      mimetype: tags['pictureType'] as String?,
      directory: artworkDirectory,
    );

    return Song(
      id: id,
      title: title,
      artist: artist,
      album: album,
      imageUrl: image == null ? '' : fileUriOf(image),
      duration: Duration(seconds: (tags['duration'] as int?) ?? 0),
      year: year == null ? '' : '$year',
      artistId: 'local:${fnv1a(artist.toLowerCase()).toRadixString(16)}',
      albumId: LocalLibrary.albumIdFor(artist, album),
    );
  }

  /// Writes the embedded cover beside the rest of the app's data so it outlives
  /// the picker's cache copy of the audio file.
  Future<String?> _writeCover({
    required String id,
    required Uint8List? bytes,
    required String? mimetype,
    required Future<Directory> Function() directory,
  }) async {
    if (bytes == null || bytes.isEmpty) return null;
    final slug = id.substring('local:'.length);
    final dir = await directory();
    final file = File('${dir.path}/$slug${_extensionFor(mimetype)}');
    try {
      if (!dir.existsSync()) await dir.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Drops rows whose file has disappeared from the device.
  ///
  /// Files are referenced where they were picked, not copied, so a cleanup by
  /// the OS or the user leaves dead entries behind.
  static Future<int> prune(LocalLibrary library) async {
    final missing = <String>[];
    for (final track in library.tracks) {
      if (!File(track.path).existsSync()) missing.add(track.song.id);
    }
    if (missing.isEmpty) return 0;
    await library.removeSongs(missing);
    return missing.length;
  }
}

// -----------------------------------------------------------------------------
// Platform plumbing
// -----------------------------------------------------------------------------

Future<List<String>?> _platformPicker() async {
  final result = await FilePicker.pickFiles(
    type: FileType.audio,
    allowMultiple: true,
    dialogTitle: 'Add music from this device',
  );
  if (result == null) return null;
  return [
    for (final file in result.files)
      if (file.path != null && file.path!.isNotEmpty) file.path!,
  ];
}

Future<Map<String, Object?>?> _isolateReader(String path) {
  return Isolate.run(() => _readTags(path));
}

Future<Directory> _defaultArtworkDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/local_artwork');
}

/// Runs off the UI isolate; the result has to be a plain map of primitives and
/// bytes so it can cross the isolate boundary.
Map<String, Object?>? _readTags(String path) {
  try {
    final meta = readMetadata(File(path), getImage: true);
    final cover = _coverOf(meta.pictures);
    return {
      'title': meta.title,
      'artist': meta.artist,
      'album': meta.album,
      'year': meta.year?.year,
      'duration': meta.duration?.inSeconds,
      'picture': cover?.bytes,
      'pictureType': cover?.mimetype,
    };
  } catch (_) {
    return null;
  }
}

/// Prefers the declared front cover; falls back to whatever picture came first.
Picture? _coverOf(List<Picture> pictures) {
  if (pictures.isEmpty) return null;
  for (final picture in pictures) {
    if (picture.pictureType == PictureType.coverFront) return picture;
  }
  return pictures.first;
}

const _imageExtensions = {
  'image/jpeg': '.jpg',
  'image/jpg': '.jpg',
  'image/png': '.png',
  'image/webp': '.webp',
  'image/bmp': '.bmp',
  'image/gif': '.gif',
};

String _extensionFor(String? mimetype) =>
    _imageExtensions[mimetype?.toLowerCase()] ?? '.jpg';

String? _str(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Last path segment, with either separator style.
String fileNameOf(String path) {
  final normalized = path.replaceAll('\\', '/');
  final index = normalized.lastIndexOf('/');
  return index < 0 ? normalized : normalized.substring(index + 1);
}

/// File name without its extension.
String stemOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return name;
  return name.substring(0, dot);
}

/// `01 - Title` and `01. Title` are track numbers, not part of the title.
String _fallbackTitle(String stem) {
  // Underscores first: `07_-_Golden_Hour` only reads as a track number once
  // the separator is a space.
  final spaced = stem.replaceAll('_', ' ');
  final stripped = spaced.replaceFirst(RegExp(r'^\s*\d{1,3}\s*[-–.]\s+'), '');
  final trimmed = stripped.trim();
  return trimmed.isEmpty ? stem : trimmed;
}

/// `file://` URI with forward slashes, which is what `Uri.parse` expects on
/// every platform.
String fileUriOf(String path) =>
    Uri.file(path).toString().replaceAll('\\', '/');
