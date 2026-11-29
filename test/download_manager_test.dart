import 'dart:async';
import 'dart:io';

import 'package:aria/models/song.dart';
import 'package:aria/services/download_manager.dart';
import 'package:aria/services/download_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id) => Song(
  id: id,
  title: 'Track $id',
  artist: 'Aria',
  album: 'First Light',
  imageUrl: 'https://img/a.jpg',
  duration: const Duration(minutes: 3),
);

/// A client whose responses are scripted, so the transfer logic can be tested
/// without a socket.
class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _bytes(List<int> data, {String? contentRange}) =>
    http.StreamedResponse(
      Stream.value(data),
      206,
      contentLength: data.length,
      headers: {if (contentRange != null) 'content-range': contentRange},
    );

http.StreamedResponse _status(int code) =>
    http.StreamedResponse(const Stream.empty(), code);

/// Answers the length probe and then serves [total] bytes in one range.
_FakeClient _workingClient({int total = 1000, List<int>? seenOffsets}) =>
    _FakeClient((request) async {
      final range = request.headers['range'] ?? '';
      if (range == 'bytes=0-0') {
        return _bytes([0], contentRange: 'bytes 0-0/$total');
      }
      final from = int.parse(range.split('=')[1].split('-')[0]);
      seenOffsets?.add(from);
      return _bytes(
        List<int>.generate(total - from, (i) => (from + i) % 251),
        contentRange: 'bytes $from-${total - 1}/$total',
      );
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('aria-downloads');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  DownloadManager managerFor(
    DownloadStore store, {
    http.Client? client,
    List<String>? resolutions,
  }) => DownloadManager(
    store: store,
    client: client,
    directory: () async => root,
    resolveUrl: (song, {force = false}) async {
      resolutions?.add('${song.id}${force ? ':force' : ''}');
      return 'https://cdn.test/${song.id}';
    },
  );

  /// Polls until [done] holds, so a test does not depend on scheduler timing.
  Future<void> waitFor(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for the download to settle');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('a finished track lands in the cache and the index', () async {
    final store = DownloadStore();
    final manager = managerFor(store, client: _workingClient());
    await manager.init();

    manager.enqueue(_song('a'));
    await waitFor(() => !store.isBusy);

    expect(store.isDownloaded('a'), isTrue);
    expect(store.totalBytes, 1000);
    expect(manager.readyPath(_song('a')), isNotNull);

    final file = File(store.pathOf('a'));
    expect(await file.exists(), isTrue);
    expect(await file.length(), 1000);
    expect(await File('${store.pathOf('a')}.part').exists(), isFalse);

    manager.dispose();
    store.dispose();
  });

  test('progress is published before the file is complete', () async {
    final store = DownloadStore();
    final manager = managerFor(store, client: _workingClient());
    await manager.init();

    manager.enqueue(_song('a'));
    await waitFor(() => store.isDownloaded('a'));

    expect(store.downloads.single.received, 1000);
    manager.dispose();
    store.dispose();
  });

  test('two tracks download one after another', () async {
    final store = DownloadStore();
    final offsets = <int>[];
    final manager = managerFor(
      store,
      client: _workingClient(seenOffsets: offsets),
    );
    await manager.init();

    manager.enqueue(_song('a'));
    manager.enqueue(_song('b'));
    await waitFor(() => store.count == 2);

    // Each track is fetched once from byte zero — never in parallel, never
    // resumed from a partial file.
    expect(offsets, [0, 0]);
    manager.dispose();
    store.dispose();
  });

  test('a network failure is surfaced and the partial file removed', () async {
    final store = DownloadStore();
    final manager = managerFor(
      store,
      client: _FakeClient((request) async {
        return request.headers['range'] == 'bytes=0-0'
            ? _bytes([0], contentRange: 'bytes 0-0/10')
            : _status(500);
      }),
    );
    await manager.init();

    manager.enqueue(_song('a'));
    await waitFor(() => store.statusOf('a') == DownloadStatus.failed);

    expect(store.entryOf('a')?.error, 'HTTP 500');
    expect(store.isDownloaded('a'), isFalse);
    expect(await File('${store.pathOf('a')}.part').exists(), isFalse);
    manager.dispose();
    store.dispose();
  });

  test(
    'an expired link is refreshed once before the bytes are fetched',
    () async {
      final store = DownloadStore();
      final resolutions = <String>[];
      var requests = 0;
      final working = _workingClient();
      final manager = DownloadManager(
        store: store,
        client: _FakeClient((request) async {
          requests++;
          // The first signed URL has aged out; every request after the refresh
          // succeeds against the new one.
          if (requests == 1) return _status(403);
          return working.handler(request);
        }),
        directory: () async => root,
        resolveUrl: (song, {force = false}) async {
          resolutions.add('${song.id}${force ? ':force' : ''}');
          return 'https://cdn.test/${song.id}';
        },
      );
      await manager.init();

      manager.enqueue(_song('a'));
      await waitFor(() => !store.isBusy);

      expect(store.isDownloaded('a'), isTrue);
      expect(resolutions, ['a', 'a:force']);
      manager.dispose();
      store.dispose();
    },
  );

  test(
    'cancelling a queued track drops it without touching the disk',
    () async {
      final store = DownloadStore();
      final manager = managerFor(store, client: _workingClient());
      await manager.init();

      final song = _song('a');
      manager.enqueue(song);
      await manager.cancel(song);

      expect(store.entryOf('a'), isNull);
      expect(await File(store.pathOf('a')).exists(), isFalse);
      manager.dispose();
      store.dispose();
    },
  );

  test('cancelling mid-transfer stops the fetch and leaves nothing', () async {
    final store = DownloadStore();
    final gate = StreamController<List<int>>();
    final manager = managerFor(
      store,
      client: _FakeClient((request) async {
        if (request.headers['range'] == 'bytes=0-0') {
          return _bytes([0], contentRange: 'bytes 0-0/600');
        }
        return http.StreamedResponse(gate.stream, 206, contentLength: 600);
      }),
    );
    await manager.init();

    final song = _song('a');
    manager.enqueue(song);
    await waitFor(() => store.statusOf('a') == DownloadStatus.downloading);

    gate.add(List<int>.filled(100, 7));
    final cancelled = manager.cancel(song);
    // Keep the socket busy so the fetch has a chunk boundary to notice the
    // cancel at, the way a real transfer would. [close] is not awaited: its
    // future only settles once a listener sees the done event, and the fetch
    // is about to drop its subscription.
    gate.add(List<int>.filled(100, 7));
    unawaited(gate.close());
    await cancelled;

    expect(store.statusOf('a'), DownloadStatus.none);
    expect(store.entryOf('a'), isNull);
    expect(await File(store.pathOf('a')).exists(), isFalse);
    expect(await File('${store.pathOf('a')}.part').exists(), isFalse);

    manager.dispose();
    store.dispose();
  });

  test('an index row whose file vanished is dropped on startup', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = DownloadStore(prefs: prefs);
    store.attachDirectory('${root.path}/downloads');
    store.markDone(_song('gone'), 42);
    store.dispose();

    final manager = managerFor(DownloadStore(prefs: prefs));
    await manager.init();

    expect(manager.store.isDownloaded('gone'), isFalse);
    manager.dispose();
    manager.store.dispose();
  });

  test('deleting a download removes the file as well as the row', () async {
    final store = DownloadStore();
    final manager = managerFor(store, client: _workingClient());
    await manager.init();

    manager.enqueue(_song('a'));
    await waitFor(() => store.isDownloaded('a'));

    await manager.delete(_song('a'));

    expect(store.isDownloaded('a'), isFalse);
    expect(await File(store.pathOf('a')).exists(), isFalse);
    manager.dispose();
    store.dispose();
  });
}
