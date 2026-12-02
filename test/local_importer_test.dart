import 'dart:io';
import 'dart:typed_data';

import 'package:aria/models/song.dart';
import 'package:aria/services/local_importer.dart';
import 'package:aria/services/local_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _tags({
  String? title,
  String? artist,
  String? album,
  int? year,
  int? duration,
  Uint8List? picture,
  String? pictureType,
}) => {
  'title': title,
  'artist': artist,
  'album': album,
  'year': year,
  'duration': duration,
  'picture': picture,
  'pictureType': pictureType,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late Directory artworkDir;

  setUp(() async {
    artworkDir = await Directory.systemTemp.createTemp('aria_art_');
  });

  tearDown(() async {
    if (artworkDir.existsSync()) await artworkDir.delete(recursive: true);
  });

  LocalImporter importerFor(
    Map<String, Map<String, Object?>?> tags, {
    List<String>? picked,
    bool copyPickedFiles = false,
    AudioFileCopier? copier,
  }) => LocalImporter(
    picker: () async => picked,
    reader: (path) async => tags[path],
    artworkDirectory: () async => artworkDir,
    copyPickedFiles: copyPickedFiles,
    copier: copier,
  );

  group('picking', () {
    test('a cancelled chooser is null, not an empty list', () async {
      final importer = importerFor({}, picked: null);
      expect(await importer.pickAudioFiles(), isNull);
    });

    test('the chooser passes the paths through', () async {
      final importer = importerFor({}, picked: ['/a.mp3', '/b.flac']);
      expect(await importer.pickAudioFiles(), ['/a.mp3', '/b.flac']);
    });
  });

  group('tag mapping', () {
    test('tags become a playable song', () async {
      final importer = importerFor({
        '/music/a.flac': _tags(
          title: 'Everything I Wanted',
          artist: 'Billie Eilish',
          album: 'When We All Fall Asleep',
          year: 2019,
          duration: 242,
        ),
      });

      final outcome = await importer.read(['/music/a.flac']);
      final song = outcome.tracks.single.song;

      expect(outcome.added, 1);
      expect(outcome.failed, 0);
      expect(song.title, 'Everything I Wanted');
      expect(song.artist, 'Billie Eilish');
      expect(song.album, 'When We All Fall Asleep');
      expect(song.year, '2019');
      expect(song.duration, const Duration(seconds: 242));
      expect(song.id, startsWith('local:'));
      expect(
        song.albumId,
        LocalLibrary.albumIdFor('Billie Eilish', 'When We All Fall Asleep'),
      );
      expect(outcome.tracks.single.path, '/music/a.flac');
      expect(song.streamUrl, isNull);
    });

    test('the id follows the path, so reimporting matches', () async {
      final importer = importerFor({'/music/a.mp3': _tags(title: 'One')});

      final first = await importer.read(['/music/a.mp3']);
      final second = await importer.read(['/music/a.mp3']);

      expect(first.tracks.single.song.id, second.tracks.single.song.id);
    });

    test('different paths stay distinct even with identical tags', () async {
      final importer = importerFor({
        '/music/a.mp3': _tags(title: 'Same'),
        '/music/copy/a.mp3': _tags(title: 'Same'),
      });

      final outcome = await importer.read([
        '/music/a.mp3',
        '/music/copy/a.mp3',
      ]);
      expect(outcome.tracks.map((t) => t.song.id).toSet(), hasLength(2));
    });

    test('a tagless file falls back to its name', () async {
      final importer = importerFor({'/music/07_-_Golden_Hour.mp3': _tags()});

      final song = (await importer.read([
        '/music/07_-_Golden_Hour.mp3',
      ])).tracks.single.song;

      expect(song.title, 'Golden Hour');
      expect(song.artist, 'Unknown Artist');
      expect(song.album, 'Unknown Album');
      expect(song.year, '');
      expect(song.duration, Duration.zero);
    });

    test('blank tags count as missing', () async {
      final importer = importerFor({
        '/music/x.wav': _tags(title: '   ', artist: '', album: '  '),
      });

      final song = (await importer.read(['/music/x.wav'])).tracks.single.song;
      expect(song.title, 'x');
      expect(song.artist, 'Unknown Artist');
      expect(song.album, 'Unknown Album');
    });

    test('unreadable files are reported, not fatal', () async {
      final importer = importerFor({
        '/music/good.mp3': _tags(title: 'Good'),
        '/music/bad.mp3': null,
      });

      final outcome = await importer.read([
        '/music/bad.mp3',
        '/music/good.mp3',
      ]);

      expect(outcome.added, 1);
      expect(outcome.failed, 1);
      expect(outcome.skipped, ['bad.mp3']);
      expect(outcome.tracks.single.song.title, 'Good');
    });

    test('progress is reported once per file, in order', () async {
      final importer = importerFor({
        '/a.mp3': _tags(title: 'A'),
        '/b.mp3': _tags(title: 'B'),
      });
      final seen = <String>[];

      await importer.read([
        '/a.mp3',
        '/b.mp3',
      ], onProgress: (done, total) => seen.add('$done/$total'));

      expect(seen, ['1/2', '2/2']);
    });
  });

  group('iOS-safe copies', () {
    test('a copied pick is read and stored at its stable path', () async {
      final picked = '/picker-cache/a.mp3';
      final stable = '${artworkDir.path}/copied.mp3';
      final copied = <String>[];
      final importer = importerFor(
        {stable: _tags(title: 'Copied')},
        copyPickedFiles: true,
        copier: (path) async {
          copied.add(path);
          return stable;
        },
      );

      final outcome = await importer.read([picked]);

      expect(copied, [picked]);
      expect(outcome.added, 1);
      expect(outcome.tracks.single.path, stable);
      expect(outcome.tracks.single.song.id, startsWith('local:'));
    });

    test('a failed copy is skipped instead of storing a dead path', () async {
      final progress = <String>[];
      final importer = importerFor(
        {'/picker-cache/a.mp3': _tags(title: 'Fallback')},
        copyPickedFiles: true,
        copier: (_) async => throw StateError('denied'),
      );

      final outcome = await importer.read([
        '/picker-cache/a.mp3',
      ], onProgress: (done, total) => progress.add('$done/$total'));

      expect(outcome.added, 0);
      expect(outcome.skipped, ['a.mp3']);
      expect(progress, ['1/1']);
    });
  });

  group('covers', () {
    test('an embedded picture is cached as a file URI', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final importer = importerFor({
        '/music/a.mp3': _tags(
          title: 'Covered',
          picture: bytes,
          pictureType: 'image/png',
        ),
      });

      final song = (await importer.read(['/music/a.mp3'])).tracks.single.song;

      expect(song.imageUrl, startsWith('file://'));
      expect(song.imageUrl, endsWith('.png'));
      final written = File(Uri.parse(song.imageUrl).toFilePath());
      expect(written.existsSync(), isTrue);
      expect(written.readAsBytesSync(), bytes);
    });

    test('an unknown mimetype still lands on a usable extension', () async {
      final importer = importerFor({
        '/music/a.mp3': _tags(
          title: 'Covered',
          picture: Uint8List.fromList([9]),
          pictureType: 'image/avif',
        ),
      });

      final song = (await importer.read(['/music/a.mp3'])).tracks.single.song;
      expect(song.imageUrl, endsWith('.jpg'));
    });

    test('no picture leaves the artwork empty', () async {
      final importer = importerFor({'/music/a.mp3': _tags(title: 'Bare')});
      final song = (await importer.read(['/music/a.mp3'])).tracks.single.song;

      expect(song.imageUrl, isEmpty);
      expect(artworkDir.listSync(), isEmpty);
    });
  });

  group('prune', () {
    test('rows whose file vanished are dropped', () async {
      final library = LocalLibrary();
      await library.load();
      final present = File('${artworkDir.path}/keep.mp3')
        ..writeAsBytesSync([0]);
      await library.addAll([
        LocalTrack(
          song: const Song(
            id: 'local:keep',
            title: 'Keep',
            artist: 'A',
            album: 'B',
            imageUrl: '',
            duration: Duration.zero,
          ),
          path: present.path,
          addedAt: 1,
        ),
        LocalTrack(
          song: const Song(
            id: 'local:gone',
            title: 'Gone',
            artist: 'A',
            album: 'B',
            imageUrl: '',
            duration: Duration.zero,
          ),
          path: '${artworkDir.path}/gone.mp3',
          addedAt: 2,
        ),
      ]);

      final removed = await LocalImporter.prune(library);

      expect(removed, 1);
      expect(library.songs.single.id, 'local:keep');
      library.dispose();
    });

    test('a library that is all present is left alone', () async {
      final library = LocalLibrary();
      await library.load();
      library.dispose();

      expect(await LocalImporter.prune(library), 0);
    });
  });

  group('path helpers', () {
    test('the file name handles both separators', () {
      expect(fileNameOf('/music/a.mp3'), 'a.mp3');
      expect(fileNameOf(r'C:\music\a.mp3'), 'a.mp3');
      expect(fileNameOf('a.mp3'), 'a.mp3');
    });

    test('the stem drops only a real extension', () {
      expect(stemOf('a.mp3'), 'a');
      expect(stemOf('01 - a.flac'), '01 - a');
      expect(stemOf('.hidden'), '.hidden');
      expect(stemOf('noext'), 'noext');
    });

    test('artwork URIs use forward slashes', () {
      // `Uri.file` reads the path in the host platform's style, so the
      // `file:///` prefix is only guaranteed for a path of the host platform.
      // A Windows path on macOS/Linux is escaped instead of resolved.
      expect(fileUriOf('/var/mobile/art/a.jpg'), startsWith('file:///'));
      expect(fileUriOf('/var/mobile/art/a.jpg'), isNot(contains(r'\')));
      expect(fileUriOf(r'C:\art\a.jpg'), isNot(contains(r'\')));
    });
  });
}
