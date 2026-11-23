import 'dart:math';

import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song(String id) => Song(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 180),
);

void main() {
  final queue = [_song('a'), _song('b'), _song('c'), _song('d'), _song('e')];

  test('shuffle keeps the anchor first and every song exactly once', () {
    final order = buildPlaybackOrder(
      queue: queue,
      shuffle: true,
      anchor: queue[3],
      random: Random(7),
    );

    expect(order.length, queue.length);
    expect(order.first.id, 'd');
    expect(order.map((s) => s.id).toSet(), queue.map((s) => s.id).toSet());
  });

  test('enabling shuffle does not change which song is playing', () {
    // The anchor is a mid-queue song, the case that used to jump tracks.
    for (final anchor in queue) {
      final order = buildPlaybackOrder(
        queue: queue,
        shuffle: true,
        anchor: anchor,
        random: Random(1),
      );
      expect(order.first.id, anchor.id);
    }
  });

  test('disabling shuffle restores the original queue order', () {
    final shuffled = buildPlaybackOrder(
      queue: queue,
      shuffle: true,
      anchor: queue[2],
      random: Random(3),
    );
    expect(shuffled.first.id, 'c');

    final restored = buildPlaybackOrder(
      queue: queue,
      shuffle: false,
      anchor: shuffled.first,
    );
    expect(restored.map((s) => s.id), queue.map((s) => s.id));
  });

  test('empty queue yields an empty order', () {
    expect(buildPlaybackOrder(queue: const [], shuffle: true), isEmpty);
    expect(buildPlaybackOrder(queue: const [], shuffle: false), isEmpty);
  });

  test('missing anchor falls back to the head of the queue', () {
    final order = buildPlaybackOrder(
      queue: queue,
      shuffle: true,
      anchor: _song('zzz'),
      random: Random(5),
    );
    expect(order.length, queue.length);
    expect(order.first.id, 'a');
  });

  test('same-order detection only matches identical id sequences', () {
    expect(hasSameSongOrder(queue, List<Song>.from(queue)), isTrue);
    expect(hasSameSongOrder(queue, queue.reversed.toList()), isFalse);
    expect(hasSameSongOrder(queue, queue.take(4).toList()), isFalse);
    expect(hasSameSongOrder(const <Song>[], const <Song>[]), isTrue);
  });
}
