import 'package:flutter_test/flutter_test.dart';

import 'package:aria/models/song.dart';

void main() {
  test('Song serialises and round-trips through JSON', () {
    const song = Song(
      id: 'abc123',
      title: 'Tum Hi Ho',
      artist: 'Arijit Singh',
      album: 'Aashiqui 2',
      imageUrl: 'https://example.com/art.jpg',
      duration: Duration(seconds: 261),
    );

    final restored = Song.fromJson(song.toJson());

    expect(restored.id, song.id);
    expect(restored.title, song.title);
    expect(restored.artist, song.artist);
    expect(restored.album, song.album);
    expect(restored.duration, song.duration);
  });

  test('copyWith preserves identity fields', () {
    const song = Song(
      id: 'x',
      title: 'Title',
      artist: 'Artist',
      album: 'Album',
      imageUrl: '',
      duration: Duration(seconds: 10),
    );

    final streamed = song.copyWith(streamUrl: 'https://cdn/x.mp4');

    expect(streamed.streamUrl, 'https://cdn/x.mp4');
    expect(streamed.id, song.id);
    expect(streamed.title, song.title);
  });

  test('equality is based on id', () {
    const a = Song(
      id: 'same',
      title: 'A',
      artist: '',
      album: '',
      imageUrl: '',
      duration: Duration.zero,
    );
    const b = Song(
      id: 'same',
      title: 'B',
      artist: '',
      album: '',
      imageUrl: '',
      duration: Duration.zero,
    );

    expect(a, b);
  });
}
