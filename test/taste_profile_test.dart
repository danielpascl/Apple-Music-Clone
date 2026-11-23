import 'package:flutter_test/flutter_test.dart';

import 'package:aria/models/collection.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/regions.dart';
import 'package:aria/services/taste_profile.dart';

Song _song(String id, String artist, {String art = ''}) => Song(
  id: id,
  title: 'Track $id',
  artist: artist,
  album: 'Album',
  imageUrl: art,
  duration: const Duration(seconds: 200),
);

void main() {
  group('primaryArtist', () {
    test('keeps the first name of a collaboration', () {
      expect(TasteProfile.primaryArtist('Bernadya, Nadin Amizah'), 'Bernadya');
      expect(TasteProfile.primaryArtist('Tulus feat. Yura'), 'Tulus');
      expect(TasteProfile.primaryArtist('Hindia ft. Sal Priadi'), 'Hindia');
      expect(TasteProfile.primaryArtist('Sheila On 7'), 'Sheila On 7');
    });

    test('trims a trailing separator left by a split', () {
      expect(TasteProfile.primaryArtist('Bernadya & '), 'Bernadya');
      expect(TasteProfile.primaryArtist('  '), '');
    });
  });

  group('TasteProfile.from', () {
    test('is empty without any listening history', () {
      final profile = TasteProfile.from();
      expect(profile.isEmpty, isTrue);
      expect(profile.artists, isEmpty);
      expect(profile.signature, isEmpty);
    });

    test('ranks saved artists above played ones', () {
      final profile = TasteProfile.from(
        favourites: [_song('a', 'Bernadya')],
        recents: [
          _song('b', 'Tulus'),
          _song('c', 'Tulus'),
          _song('d', 'Bernadya'),
        ],
      );
      // Bernadya: 3 (saved) + 2 (played) = 5; Tulus: 2 + 2 = 4.
      expect(profile.artists.first, 'Bernadya');
      expect(profile.artists[1], 'Tulus');
    });

    test('counts every track by the same artist', () {
      final profile = TasteProfile.from(
        recents: [
          _song('a', 'Bernadya'),
          _song('b', 'Bernadya'),
          _song('c', 'Bernadya'),
          _song('d', 'Tulus'),
        ],
      );
      expect(profile.artists, ['Bernadya', 'Tulus']);
    });

    test('collapses name casing instead of splitting the score', () {
      final profile = TasteProfile.from(
        favourites: [_song('a', 'bernadya')],
        recents: [_song('b', 'Bernadya')],
      );
      expect(profile.artists, ['bernadya']);
    });

    test('caps the seeds so a big library cannot fan out', () {
      final profile = TasteProfile.from(
        favourites: [for (var i = 0; i < 9; i++) _song('$i', 'Artist $i')],
      );
      expect(profile.artists.length, 5);
    });

    test('keeps the first cover seen for each artist', () {
      final profile = TasteProfile.from(
        favourites: [_song('a', 'Bernadya', art: 'fav.jpg')],
        recents: [_song('b', 'Bernadya', art: 'recent.jpg')],
      );
      expect(profile.artFor('Bernadya'), 'fav.jpg');
      // Lookup ignores casing so a mixed-case credit still finds its cover.
      expect(profile.artFor('bernadya'), 'fav.jpg');
    });

    test('ignores empty artwork instead of overwriting a real cover', () {
      final profile = TasteProfile.from(
        recents: [
          _song('a', 'Bernadya', art: 'cover.jpg'),
          _song('b', 'Bernadya'),
        ],
      );
      expect(profile.artFor('Bernadya'), 'cover.jpg');
    });

    test('signature changes when the leading artists change', () {
      final a = TasteProfile.from(favourites: [_song('a', 'Bernadya')]);
      final b = TasteProfile.from(favourites: [_song('a', 'Tulus')]);
      expect(a.signature, isNot(b.signature));
    });
  });

  group('TasteProfile.mixes', () {
    test('has nothing to offer without a profile', () {
      expect(TasteProfile.from().mixes, isEmpty);
    });

    test('makes one artist radio per seed, in ranked order', () {
      final profile = TasteProfile.from(
        favourites: [
          _song('a', 'Bernadya', art: 'bernadya.jpg'),
          _song('b', 'Tulus', art: 'tulus.jpg'),
        ],
      );
      final mixes = profile.mixes;

      expect(mixes.length, 2);
      expect(mixes.first.title, 'Bernadya');
      expect(mixes.first.subtitle, 'Artist Radio');
      expect(mixes.first.kind, CollectionKind.station);
      expect(mixes.first.query, 'Bernadya');
      expect(mixes.first.imageUrl, 'bernadya.jpg');
      expect(mixes.last.title, 'Tulus');
    });

    test('lower-cases the id so a casing change does not duplicate a card', () {
      final profile = TasteProfile.from(favourites: [_song('a', 'Bernadya')]);
      expect(profile.mixes.single.id, 'station:artist:bernadya');
    });
  });

  group('regionLanguage', () {
    test('maps Indonesia to Bahasa Indonesia', () {
      expect(regionLanguage('ID'), 'id');
    });

    test('falls back to English for unmapped markets', () {
      expect(regionLanguage('US'), 'en');
      expect(regionLanguage('ZZ'), 'en');
    });

    test('every mapped language is offered in the picker', () {
      for (final entry in ariaRegions) {
        final code = regionLanguage(entry.$1);
        expect(
          ariaLanguages.any((language) => language.$1 == code),
          isTrue,
          reason: '${entry.$1} maps to an unlisted language $code',
        );
      }
    });
  });
}
