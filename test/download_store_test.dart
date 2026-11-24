import 'package:aria/models/song.dart';
import 'package:aria/services/download_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id, {String title = 'Track'}) => Song(
  id: id,
  title: '$title $id',
  artist: 'Aria',
  album: 'First Light',
  imageUrl: 'https://img/a.jpg',
  duration: const Duration(minutes: 3),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('state', () {
    test('a fresh store holds nothing', () {
      final store = DownloadStore();

      expect(store.count, 0);
      expect(store.totalBytes, 0);
      expect(store.downloads, isEmpty);
      expect(store.active, isEmpty);
      expect(store.isBusy, isFalse);
      expect(store.statusOf('a'), DownloadStatus.none);
      expect(store.isDownloaded('a'), isFalse);
      store.dispose();
    });

    test('progress is reported until the file is complete', () {
      final store = DownloadStore();
      final song = _song('a');

      store.markQueued(song);
      expect(store.statusOf('a'), DownloadStatus.queued);
      expect(store.active.single.progress, isNull);
      expect(store.isBusy, isTrue);

      store.markProgress(song, 250, 1000);
      expect(store.statusOf('a'), DownloadStatus.downloading);
      expect(store.active.single.progress, 0.25);

      store.markDone(song, 1000);
      expect(store.statusOf('a'), DownloadStatus.done);
      expect(store.isBusy, isFalse);
      expect(store.active, isEmpty);
      expect(store.downloads.single.progress, 1);
      expect(store.totalBytes, 1000);
      store.dispose();
    });

    test('a failed download keeps its reason and is not counted', () {
      final store = DownloadStore();
      final song = _song('a');

      store.markFailed(song, 'No connection');

      expect(store.statusOf('a'), DownloadStatus.failed);
      expect(store.entryOf('a')?.error, 'No connection');
      expect(store.count, 0);
      expect(store.totalBytes, 0);
      expect(store.isBusy, isFalse);
      store.dispose();
    });

    test('a cancelled download leaves no entry behind', () {
      final store = DownloadStore();
      final song = _song('a');
      store.markQueued(song);

      store.markCancelled(song);

      expect(store.entryOf('a'), isNull);
      expect(store.isBusy, isFalse);
      store.dispose();
    });

    test('downloads are listed newest first', () {
      final store = DownloadStore();
      store.markDone(_song('old'), 10);
      store.markDone(_song('new'), 10);

      expect(store.downloads.map((e) => e.song.id), ['new', 'old']);
      store.dispose();
    });

    test('forget drops the entry and the byte count', () {
      final store = DownloadStore();
      final song = _song('a');
      store.markDone(song, 500);

      store.forget(song);

      expect(store.count, 0);
      expect(store.totalBytes, 0);
      expect(store.statusOf('a'), DownloadStatus.none);
      store.dispose();
    });
  });

  group('paths', () {
    test('the file is named after the video id', () {
      final store = DownloadStore()..attachDirectory('/data/app/downloads');

      expect(store.pathOf('abc123'), '/data/app/downloads/abc123.m4a');
      store.dispose();
    });

    test('a trailing slash does not double up', () {
      final store = DownloadStore()..attachDirectory('/data/app/downloads/');

      expect(store.pathOf('abc123'), '/data/app/downloads/abc123.m4a');
      store.dispose();
    });

    test('unsafe characters are replaced', () {
      final store = DownloadStore()..attachDirectory('/d');

      expect(store.pathOf('../etc/passwd'), '/d/___etc_passwd.m4a');
      store.dispose();
    });
  });

  group('persistence', () {
    test('a finished download survives a reload', () async {
      final prefs = await SharedPreferences.getInstance();
      final song = _song('a');
      final store = DownloadStore(prefs: prefs)..attachDirectory('/d');
      store.markDone(song, 2048);
      store.dispose();

      final reloaded = DownloadStore(prefs: prefs);
      await reloaded.load();

      expect(reloaded.count, 1);
      expect(reloaded.isDownloaded('a'), isTrue);
      expect(reloaded.downloads.single.song.title, song.title);
      expect(reloaded.totalBytes, 2048);
      reloaded.dispose();
    });

    test('in-flight entries are not persisted', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = DownloadStore(prefs: prefs);
      store.markQueued(_song('a'));
      store.markProgress(_song('a'), 10, 100);
      store.dispose();

      final reloaded = DownloadStore(prefs: prefs);
      await reloaded.load();

      expect(reloaded.count, 0);
      expect(reloaded.entryOf('a'), isNull);
      reloaded.dispose();
    });

    test('unreadable data is ignored rather than thrown', () async {
      SharedPreferences.setMockInitialValues({'aria.downloads.v1': '{nope'});
      final store = DownloadStore();
      await store.load();

      expect(store.count, 0);
      expect(store.isLoaded, isTrue);
      store.dispose();
    });
  });
}
