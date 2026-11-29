import 'dart:io';

import 'package:aria/models/song.dart';
import 'package:aria/ui/widgets/share_lyrics_sheet.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_test/flutter_test.dart';

const _song = Song(
  id: 'song0000001',
  title: 'Bertahan Lama',
  artist: 'Bernadya',
  album: 'Sialnya, Hidup Harus Tetap Berjalan',
  imageUrl: '',
  duration: Duration(seconds: 210),
);

const _lines = ['Baris satu', 'Baris dua', 'Baris tiga', 'Baris empat'];

Widget _harness({
  int? initialIndex,
  Rect? sharePositionOrigin,
  LyricsShareInvoker? shareInvoker,
}) => CupertinoApp(
  home: Builder(
    builder: (context) => CupertinoPageScaffold(
      child: Center(
        child: CupertinoButton(
          onPressed: () => showShareLyrics(
            context,
            song: _song,
            lines: _lines,
            attribution: 'Sumber: LyricFind',
            initialIndex: initialIndex,
            sharePositionOrigin: sharePositionOrigin,
            shareInvoker: shareInvoker,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

Future<void> _open(
  WidgetTester tester, {
  int? initialIndex,
  Rect? sharePositionOrigin,
  LyricsShareInvoker? shareInvoker,
}) async {
  await tester.pumpWidget(
    _harness(
      initialIndex: initialIndex,
      sharePositionOrigin: sharePositionOrigin,
      shareInvoker: shareInvoker,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    final temp = Directory.systemTemp.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            if (call.method == 'getTemporaryDirectory' ||
                call.method == 'getApplicationSupportDirectory') {
              return temp;
            }
            return null;
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  testWidgets('the sheet opens with every line to pick from', (tester) async {
    await _open(tester);

    expect(find.text('Select Lyrics'), findsOneWidget);
    expect(find.text('Tap a line to start'), findsOneWidget);
    for (final line in _lines) {
      expect(find.text(line), findsOneWidget);
    }
  });

  testWidgets('a line already playing is picked on open', (tester) async {
    await _open(tester, initialIndex: 2);

    expect(find.text('1 line selected'), findsOneWidget);
    // The count is the only visible cue at a glance, and it must agree with
    // what the card would carry.
    expect(find.text('Select Lyrics'), findsOneWidget);
  });

  testWidgets('picking lines counts them and offers the preview', (
    tester,
  ) async {
    await _open(tester);

    await tester.tap(find.text('Baris dua'));
    await tester.pumpAndSettle();
    expect(find.text('1 line selected'), findsOneWidget);

    await tester.tap(find.text('Baris tiga'));
    await tester.pumpAndSettle();
    expect(find.text('2 lines selected'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Share Lyrics'), findsOneWidget);
  });

  testWidgets('a fourth line is refused with an explanation', (tester) async {
    await _open(tester);

    for (final line in ['Baris satu', 'Baris dua', 'Baris tiga']) {
      await tester.tap(find.text(line));
      await tester.pumpAndSettle();
    }
    expect(find.text('3 lines selected'), findsOneWidget);

    await tester.tap(find.text('Baris empat'));
    await tester.pumpAndSettle();
    expect(find.text('Three lines at most'), findsOneWidget);
    expect(find.text('3 lines selected'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Three lines at most'), findsNothing);
  });

  testWidgets('Continue does nothing until a line is picked', (tester) async {
    await _open(tester);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    // Still on the picker: a card with no words has nothing to say.
    expect(find.text('Select Lyrics'), findsOneWidget);
  });

  testWidgets('Back returns from the preview to the picker', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Baris satu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Select Lyrics'), findsOneWidget);
  });

  test('the iPad popover anchor reaches the platform share params', () {
    final origin = Rect.fromLTWH(12, 34, 56, 78);
    final params = lyricsShareParams(
      song: _song,
      image: XFile('aria-lyrics.png', mimeType: 'image/png'),
      sharePositionOrigin: origin,
    );

    expect(params.sharePositionOrigin, origin);
    expect(params.text, 'Bertahan Lama · Bernadya');
    expect(params.files, hasLength(1));
  });
}
