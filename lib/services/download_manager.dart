import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import 'download_store.dart';

/// Thrown when the CDN rejects a signed URL that has aged out.
class _Expired implements Exception {
  const _Expired();
}

/// Thrown when the download should stop: the listener cancelled it, or the
/// manager is being torn down.
class _Cancelled implements Exception {
  const _Cancelled();
}

/// Fetches track bytes into the app's private storage and keeps
/// [DownloadStore]'s index in step with what is actually on disk.
///
/// The stream URL is looked up through [resolveUrl] rather than a
/// [YtMusicApi] so the whole fetch can be exercised without a network.
///
/// Downloads run one at a time: a queue of ten tracks would otherwise open ten
/// connections to the same CDN, and the last one finishes no sooner.
class DownloadManager {
  DownloadManager({
    required DownloadStore store,
    required Future<String?> Function(Song song, {bool force}) resolveUrl,
    http.Client? client,
    Future<Directory> Function()? directory,
  }) : _store = store,
       _resolveUrl = resolveUrl,
       _client = client ?? http.Client(),
       _directory = directory ?? getApplicationSupportDirectory;

  /// How often a running download may publish progress. Every chunk would
  /// rebuild the whole list.
  static const _progressStep = Duration(milliseconds: 250);

  final DownloadStore _store;
  final Future<String?> Function(Song song, {bool force}) _resolveUrl;
  final http.Client _client;
  final Future<Directory> Function() _directory;

  final _pending = <Song>[];

  /// Tracks the listener asked to stop while their bytes were in flight.
  final _cancelled = <String>{};

  /// Songs whose fetch has started. [cancel] needs this because a download
  /// that is still on its length probe looks queued in the store.
  final _active = <String>{};

  /// Fetches that have not settled yet, keyed by song id. [cancel] and
  /// [delete] wait on the matching future so the partial file is closed and
  /// removed by the time they return.
  final _inflight = <String, Future<void>>{};

  bool _running = false;
  bool _closed = false;

  DownloadStore get store => _store;

  /// Resolves the cache folder, drops index rows whose file vanished (a
  /// cleared app-data folder, a reinstall), then reads the index.
  Future<void> init() async {
    try {
      final root = await _directory();
      final dir = Directory('${root.path}/downloads');
      if (!await dir.exists()) await dir.create(recursive: true);
      _store.attachDirectory(dir.path.replaceAll('\\', '/'));
    } catch (e) {
      debugPrint('Aria: downloads are unavailable: $e');
    }
    if (!_store.isLoaded) await _store.load();
    if (_store.directory.isNotEmpty) await _pruneMissingFiles();
  }

  Future<void> _pruneMissingFiles() async {
    for (final entry in _store.downloads) {
      final path = _store.pathOf(entry.song.id);
      if (await File(path).exists()) continue;
      _store.forget(entry.song);
    }
  }

  /// The file to play for [song], or null when it is not cached.
  String? readyPath(Song song) {
    if (!_store.isDownloaded(song.id)) return null;
    final path = _store.pathOf(song.id);
    return File(path).existsSync() ? path : null;
  }

  /// Queues [song]. Already-downloaded and already-queued tracks are no-ops.
  void enqueue(Song song) {
    if (_closed || _store.isDownloaded(song.id)) return;
    if (_store.entryOf(song.id)?.isBusy ?? false) return;
    if (_pending.any((s) => s.id == song.id)) return;
    _cancelled.remove(song.id);
    _pending.add(song);
    _store.markQueued(song);
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_pending.isNotEmpty && !_closed) {
        final song = _pending.removeAt(0);
        if (_store.isDownloaded(song.id)) continue;
        await _fetchOne(song);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _fetchOne(Song song) async {
    final task = _runFetch(song);
    _active.add(song.id);
    _inflight[song.id] = task;
    try {
      await task;
    } finally {
      _active.remove(song.id);
      if (identical(_inflight[song.id], task)) _inflight.remove(song.id);
    }
  }

  Future<void> _runFetch(Song song) async {
    final path = _store.pathOf(song.id);
    if (_store.directory.isEmpty) {
      _store.markFailed(song, 'Storage unavailable');
      return;
    }

    final part = File('$path.part');
    try {
      _store.markProgress(song, 0, 0);
      final bytes = await _download(song, part);
      if (_closed) {
        await _deleteQuietly(part);
        return;
      }
      await part.rename(path);
      _cancelled.remove(song.id);
      _store.markDone(song, bytes);
    } on _Cancelled {
      await _deleteQuietly(part);
      _cancelled.remove(song.id);
      _store.markCancelled(song);
    } catch (e) {
      await _deleteQuietly(part);
      _cancelled.remove(song.id);
      if (_closed) return;
      debugPrint('Aria: download failed for ${song.id}: $e');
      _store.markFailed(song, _reason(e));
    }
  }

  /// Streams the whole track into [target] and returns the byte count.
  ///
  /// Mirrors [YtAudioSource]: the exact length is learned first, because the
  /// CDN answers 403 to a range that runs past the end of the file. A signed
  /// URL that ages out mid-transfer is refreshed once before giving up.
  Future<int> _download(Song song, File target) async {
    var url = await _resolve(song);
    var refreshed = false;

    var total = await _probeLength(song, url);
    if (total <= 0) throw const HttpException('Unknown track length');

    var received = 0;
    final sink = target.openWrite();
    try {
      while (received < total) {
        _checkCancelled(song);
        final request = http.Request('GET', Uri.parse(url))
          ..headers['user-agent'] = 'Aria/1.0'
          ..headers['range'] = 'bytes=$received-${total - 1}';
        final response = await _client.send(request);

        if (response.statusCode != HttpStatus.ok &&
            response.statusCode != HttpStatus.partialContent) {
          await response.stream.drain<void>();
          if (refreshed) throw const _Expired();
          if (!_isExpiry(response.statusCode)) {
            throw HttpException('HTTP ${response.statusCode}');
          }
          refreshed = true;
          url = await _resolve(song, force: true);
          total = await _probeLength(song, url);
          if (total <= 0) throw const HttpException('Unknown track length');
          continue;
        }

        var lastPublish = DateTime.fromMillisecondsSinceEpoch(0);
        var chunk = 0;
        await for (final data in response.stream) {
          _checkCancelled(song);
          sink.add(data);
          received += data.length;
          chunk += data.length;
          final now = DateTime.now();
          if (now.difference(lastPublish) >= _progressStep) {
            lastPublish = now;
            _store.markProgress(song, received, total);
          }
        }
        if (chunk == 0) break;
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    if (received != total) {
      throw HttpException('Incomplete file ($received of $total bytes)');
    }
    return received;
  }

  void _checkCancelled(Song song) {
    if (_closed || _cancelled.contains(song.id)) throw const _Cancelled();
  }

  Future<String> _resolve(Song song, {bool force = false}) async {
    final url = await _resolveUrl(song, force: force);
    if (url == null || url.isEmpty) {
      throw Exception('No stream available');
    }
    return url;
  }

  /// Learns the exact byte length with a one-byte ranged request, refreshing
  /// the signed URL once if it has already aged out.
  Future<int> _probeLength(Song song, String url) async {
    for (var attempt = 0; ; attempt++) {
      _checkCancelled(song);
      final request = http.Request('GET', Uri.parse(url))
        ..headers['user-agent'] = 'Aria/1.0'
        ..headers['range'] = 'bytes=0-0';
      final response = await _client.send(request);
      await response.stream.drain<void>();

      if (_isExpiry(response.statusCode)) {
        if (attempt > 0) throw const _Expired();
        url = await _resolve(song, force: true);
        continue;
      }
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        throw HttpException('HTTP ${response.statusCode}');
      }

      final range = response.headers['content-range'];
      if (range != null) {
        final slash = range.lastIndexOf('/');
        if (slash >= 0) {
          final value = int.tryParse(range.substring(slash + 1).trim());
          if (value != null && value > 0) return value;
        }
      }
      final length = response.contentLength;
      return length != null && length > 1 ? length : 0;
    }
  }

  static bool _isExpiry(int status) =>
      status == HttpStatus.forbidden ||
      status == HttpStatus.gone ||
      status == HttpStatus.notFound;

  static String _reason(Object error) {
    if (error is _Expired) return 'Link expired, try again';
    if (error is HttpException) return error.message;
    if (error is SocketException) return 'No connection';
    return 'Download failed';
  }

  /// Drops a track from the queue, or stops one that is already running.
  Future<void> cancel(Song song) async {
    _pending.removeWhere((s) => s.id == song.id);

    if (_active.contains(song.id)) {
      // Closing the sink from another task would corrupt the file, so the
      // fetch notices the flag at its next chunk, deletes its own partial file
      // and marks the entry cancelled. Wait for that to finish before
      // returning so a caller can immediately start a fresh download.
      _cancelled.add(song.id);
      await _inflight[song.id];
      return;
    }

    final status = _store.statusOf(song.id);
    if (status != DownloadStatus.queued && status != DownloadStatus.failed) {
      return;
    }

    _cancelled.remove(song.id);
    _store.markCancelled(song);
    await _deleteQuietly(File(_store.pathOf(song.id)));
    await _deleteQuietly(File('${_store.pathOf(song.id)}.part'));
  }

  /// Removes a finished download and its file.
  Future<void> delete(Song song) async {
    _pending.removeWhere((s) => s.id == song.id);
    if (_active.contains(song.id)) {
      _cancelled.add(song.id);
      await _inflight[song.id];
    }
    _store.forget(song);
    await _deleteQuietly(File(_store.pathOf(song.id)));
    await _deleteQuietly(File('${_store.pathOf(song.id)}.part'));
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('Aria: could not delete ${file.path}: $e');
    }
  }

  void dispose() {
    _closed = true;
    _pending.clear();
    _client.close();
  }
}
