import 'package:aria/models/collection.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/aria_audio_handler.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_audio_source.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Song _song(
  String id, {
  String title = 'Track',
  String artist = 'Artist',
  String album = 'Album',
  String albumId = '',
  String artistId = '',
  Duration duration = const Duration(minutes: 3),
}) => Song(
  id: id,
  title: title,
  artist: artist,
  album: album,
  imageUrl: 'https://img/$id.jpg',
  duration: duration,
  albumId: albumId,
  artistId: artistId,
);

class _FakeLibrary implements AriaMediaLibrary {
  _FakeLibrary({
    this.favourites = const [],
    this.recents = const [],
    this.albums = const [],
    this.playlists = const [],
    this.downloads = const [],
    this.resolved = const {},
    this.results = const [],
  });

  @override
  final List<Song> favourites;
  @override
  final List<Song> recents;
  @override
  final List<Collection> albums;
  @override
  final List<Collection> playlists;
  @override
  final List<Song> downloads;

  /// Album / playlist id → the tracks a fetch would return.
  final Map<String, List<Song>> resolved;
  final List<Song> results;
  final asked = <String>[];

  @override
  Future<List<Song>> songsOf(Collection collection) async {
    asked.add(collection.id);
    return resolved[collection.id] ?? const [];
  }

  @override
  Future<List<Song>> search(String query) async {
    asked.add('search:$query');
    return results;
  }
}

PlayerController _controller() => PlayerController(
  api: YtMusicApi(client: MockClient((_) async => http.Response('{}', 200))),
);

void main() {
  // Constructing an AudioPlayer reaches audio_session, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mediaItemFor', () {
    test('carries the fields the media session can show', () {
      final item = mediaItemFor(
        _song('a', title: 'Sunset', artist: 'Nova', album: 'Dusk'),
      );

      expect(item.id, 'a');
      expect(item.title, 'Sunset');
      expect(item.artist, 'Nova');
      expect(item.album, 'Dusk');
      expect(item.duration, const Duration(minutes: 3));
      expect(item.artUri, Uri.parse('https://img/a.jpg'));
    });

    test('leaves out fields the track does not know', () {
      final item = mediaItemFor(
        _song('b', artist: '', album: '', duration: Duration.zero),
      );

      expect(item.artist, isNull);
      expect(item.album, isNull);
      expect(item.duration, isNull);
    });

    test('passes the album and artist ids along in extras', () {
      final item = mediaItemFor(_song('c', albumId: 'MPRE1', artistId: 'UC1'));

      expect(item.extras?['albumId'], 'MPRE1');
      expect(item.extras?['artistId'], 'UC1');
    });
  });

  group('browse tree', () {
    late AriaAudioHandler handler;

    setUp(() => handler = AriaAudioHandler());
    tearDown(() => handler.detach());

    test('is empty until a library is attached', () async {
      expect(await handler.getChildren(AudioService.browsableRootId), isEmpty);
    });

    test('the root lists the folders that have something in them', () async {
      handler.attach(
        _controller(),
        _FakeLibrary(
          favourites: [_song('f')],
          recents: [_song('r')],
          albums: [const Collection(id: 'al', title: 'Dusk')],
        ),
      );

      final root = await handler.getChildren(AudioService.browsableRootId);

      expect(root.map((i) => i.title), [
        'Recently Played',
        'Favourites',
        'Albums',
      ]);
      expect(root.every((i) => i.playable == false), isTrue);
    });

    test('an empty folder is left out rather than shown empty', () async {
      handler.attach(_controller(), _FakeLibrary(favourites: [_song('f')]));

      final root = await handler.getChildren(AudioService.browsableRootId);

      expect(root.map((i) => i.title), ['Recently Played', 'Favourites']);
    });

    test('a folder lists its songs as playable items', () async {
      handler.attach(
        _controller(),
        _FakeLibrary(favourites: [_song('f1'), _song('f2')]),
      );

      final songs = await handler.getChildren('aria:favourites');

      expect(songs.map((i) => i.id), ['f1', 'f2']);
      expect(songs.every((i) => i.playable == true), isTrue);
    });

    test('downloads include only finished files', () async {
      handler.attach(_controller(), _FakeLibrary(downloads: [_song('d')]));

      final root = await handler.getChildren(AudioService.browsableRootId);
      final songs = await handler.getChildren('aria:downloads');

      expect(root.map((i) => i.title), contains('Downloads'));
      expect(songs.single.id, 'd');
    });

    test('an album fetches its tracks the first time it is opened', () async {
      final library = _FakeLibrary(
        albums: [const Collection(id: 'al', title: 'Dusk')],
        resolved: {
          'al': [_song('t1'), _song('t2')],
        },
      );
      handler.attach(_controller(), library);

      final albums = await handler.getChildren('aria:albums');
      expect(albums.single.id, 'aria:album:al');
      expect(albums.single.title, 'Dusk');

      final tracks = await handler.getChildren('aria:album:al');
      expect(tracks.map((i) => i.id), ['t1', 't2']);
      expect(library.asked, ['al']);
    });

    test('an album that already holds its tracks is not refetched', () async {
      final library = _FakeLibrary(
        albums: [
          Collection(id: 'al', title: 'Dusk', songs: [_song('t1')]),
        ],
      );
      handler.attach(_controller(), library);

      final tracks = await handler.getChildren('aria:album:al');

      expect(tracks.single.id, 't1');
      expect(library.asked, isEmpty);
    });

    test('playlists browse like albums', () async {
      final library = _FakeLibrary(
        playlists: [const Collection(id: 'pl', title: 'Mix')],
        resolved: {
          'pl': [_song('p1')],
        },
      );
      handler.attach(_controller(), library);

      final lists = await handler.getChildren('aria:playlists');
      expect(lists.single.id, 'aria:playlist:pl');

      final tracks = await handler.getChildren('aria:playlist:pl');
      expect(tracks.single.id, 'p1');
    });

    test('an id nothing recognises yields nothing', () async {
      handler.attach(_controller(), _FakeLibrary());

      expect(await handler.getChildren('aria:album:missing'), isEmpty);
      expect(await handler.getChildren('nonsense'), isEmpty);
    });

    test('the recent root is the history', () async {
      handler.attach(_controller(), _FakeLibrary(recents: [_song('r')]));

      final items = await handler.getChildren(AudioService.recentRootId);

      expect(items.single.id, 'r');
    });
  });

  group('lookups', () {
    late AriaAudioHandler handler;

    setUp(() => handler = AriaAudioHandler());
    tearDown(() => handler.detach());

    test('a browsed track can be looked up afterwards', () async {
      handler.attach(_controller(), _FakeLibrary(favourites: [_song('f')]));
      await handler.getChildren('aria:favourites');

      final item = await handler.getMediaItem('f');

      expect(item?.title, 'Track');
    });

    test('a stored track is found without browsing first', () async {
      handler.attach(_controller(), _FakeLibrary(recents: [_song('r')]));

      expect((await handler.getMediaItem('r'))?.id, 'r');
    });

    test('an unknown id resolves to null', () async {
      handler.attach(_controller(), _FakeLibrary());

      expect(await handler.getMediaItem('ghost'), isNull);
    });

    test('search returns tracks the client can play', () async {
      handler.attach(
        _controller(),
        _FakeLibrary(results: [_song('s1'), _song('s2')]),
      );

      final items = await handler.search('nova');

      expect(items.map((i) => i.id), ['s1', 's2']);
      expect(items.every((i) => i.playable == true), isTrue);
    });
  });

  group('repeat mode', () {
    late PlayerController controller;

    setUp(() => controller = _controller());
    tearDown(() => controller.dispose());

    test('starts off', () {
      expect(controller.repeatMode, RepeatMode.off);
    });

    test('cycles off, all, one and back', () {
      controller.cycleRepeat();
      expect(controller.repeatMode, RepeatMode.all);
      controller.cycleRepeat();
      expect(controller.repeatMode, RepeatMode.one);
      controller.cycleRepeat();
      expect(controller.repeatMode, RepeatMode.off);
    });

    test('can be set straight to a mode from outside', () {
      controller.setRepeat(RepeatMode.one);

      expect(controller.repeatMode, RepeatMode.one);

      controller.setRepeat(RepeatMode.off);
      expect(controller.repeatMode, RepeatMode.off);
    });

    test('the handler maps a session mode onto the controller', () async {
      final handler = AriaAudioHandler()..attach(controller, _FakeLibrary());

      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      expect(controller.repeatMode, RepeatMode.one);

      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      expect(controller.repeatMode, RepeatMode.all);

      await handler.setRepeatMode(AudioServiceRepeatMode.none);
      expect(controller.repeatMode, RepeatMode.off);

      handler.detach();
    });
  });
}
