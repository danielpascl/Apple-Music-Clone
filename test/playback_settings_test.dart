import 'package:aria/services/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('playback defaults are neutral', () async {
    final settings = AppSettings();
    await settings.load();

    expect(settings.playbackSpeed, 1);
    expect(settings.playbackSpeedLabel, '1x');
    expect(settings.crossfadeSeconds, 0);
    expect(settings.crossfade, Duration.zero);
    expect(settings.crossfadeLabel, 'Off');
  });

  test('speed and crossfade survive a relaunch', () async {
    final first = AppSettings();
    await first.load();
    await first.setPlaybackSpeed(1.25);
    await first.setCrossfadeSeconds(9);

    final second = AppSettings();
    await second.load();

    expect(second.playbackSpeed, 1.25);
    expect(second.crossfadeSeconds, 9);
    expect(second.crossfade, const Duration(seconds: 9));
  });

  test('a stored value outside the offered range is clamped', () async {
    SharedPreferences.setMockInitialValues({
      'aria.playbackSpeed': 5.0,
      'aria.crossfade': 40,
    });
    final settings = AppSettings();
    await settings.load();

    expect(settings.playbackSpeed, 2.0);
    expect(settings.crossfadeSeconds, 12);
  });

  test('setters clamp instead of storing what they were handed', () async {
    final settings = AppSettings();
    await settings.load();

    await settings.setPlaybackSpeed(9);
    await settings.setCrossfadeSeconds(-3);

    expect(settings.playbackSpeed, 2.0);
    expect(settings.crossfadeSeconds, 0);
  });

  test('lyrics extras start off and survive a relaunch', () async {
    final first = AppSettings();
    await first.load();
    expect(first.lyricsTranslation, isEmpty);
    expect(first.lyricsRomanization, isFalse);
    expect(first.wantsLyricsExtras, isFalse);
    expect(first.lyricsExtrasLabel, 'Original');

    await first.setLyricsTranslation('id');
    await first.setLyricsRomanization(true);
    expect(first.wantsLyricsExtras, isTrue);

    final second = AppSettings();
    await second.load();

    expect(second.lyricsTranslation, 'id');
    expect(second.lyricsRomanization, isTrue);
    expect(second.lyricsTranslationLabel, 'Bahasa Indonesia');
    expect(second.lyricsExtrasLabel, 'Bahasa Indonesia · Romanized');
  });

  test(
    'turning both extras off stops the lyrics pane asking the network',
    () async {
      final settings = AppSettings();
      await settings.load();
      await settings.setLyricsTranslation('ja');
      await settings.setLyricsRomanization(true);

      await settings.setLyricsTranslation('');
      await settings.setLyricsRomanization(false);

      expect(settings.wantsLyricsExtras, isFalse);
      expect(settings.lyricsExtrasLabel, 'Original');
    },
  );
}
