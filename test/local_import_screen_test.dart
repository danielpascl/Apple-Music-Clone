import 'dart:io';

import 'package:aria/models/collection.dart';
import 'package:aria/services/local_importer.dart';
import 'package:aria/services/local_library.dart';
import 'package:aria/ui/screens/local_import_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _tags(String title, {String album = 'First Light'}) => {
  'title': title,
  'artist': 'Aria',
  'album': album,
  'year': 2021,
  'duration': 180,
};

LocalImporter _importer(
  Map<String, Map<String, Object?>?> tags, {
  List<String>? picked,
  required Directory artworkDirectory,
}) => LocalImporter(
  picker: () async => picked,
  reader: (path) async => tags[path],
  artworkDirectory: () async => artworkDirectory,
);

Widget _harness({required LocalLibrary library, required Widget home}) =>
    ChangeNotifierProvider<LocalLibrary>.value(
      value: library,
      child: CupertinoApp(home: home),
    );

/// The progress screen spins a [CupertinoActivityIndicator] forever, so
/// `pumpAndSettle` would never return.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int steps = 60,
}) async {
  for (var i = 0; i < steps && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late Directory artwork;

  setUp(() async {
    artwork = await Directory.systemTemp.createTemp('aria_screen_art_');
  });

  tearDown(() async {
    if (artwork.existsSync()) await artwork.delete(recursive: true);
  });

  LocalImporter importer(
    Map<String, Map<String, Object?>?> tags, {
    List<String>? picked,
  }) => _importer(tags, picked: picked, artworkDirectory: artwork);

  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('picked files are saved and the new album is returned', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final library = LocalLibrary();
    await library.load();
    Collection? popped;

    await tester.pumpWidget(
      _harness(
        library: library,
        home: Builder(
          builder: (context) => CupertinoPageScaffold(
            child: Center(
              child: CupertinoButton(
                onPressed: () async {
                  popped = await Navigator.of(context).push<Collection>(
                    CupertinoPageRoute<Collection>(
                      fullscreenDialog: true,
                      builder: (_) => LocalImportScreen(
                        importer: importer(
                          {
                            '/music/a.mp3': _tags('One'),
                            '/music/b.mp3': _tags('Two'),
                          },
                          picked: ['/music/a.mp3', '/music/b.mp3'],
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpUntil(tester, () => popped != null);

    expect(tester.takeException(), isNull);
    expect(popped, isNotNull);
    expect(popped!.title, 'First Light');
    expect(popped!.songs.map((s) => s.title), ['One', 'Two']);
    expect(library.count, 2);
    expect(library.pathOfId(popped!.songs.first.id), '/music/a.mp3');
  });

  testWidgets('backing out of the picker just closes the screen', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final library = LocalLibrary();
    await library.load();
    var closed = false;

    await tester.pumpWidget(
      _harness(
        library: library,
        home: Builder(
          builder: (context) => CupertinoPageScaffold(
            child: Center(
              child: CupertinoButton(
                onPressed: () async {
                  await Navigator.of(context).push<Collection>(
                    CupertinoPageRoute<Collection>(
                      fullscreenDialog: true,
                      builder: (_) => LocalImportScreen(
                        importer: importer({}, picked: null),
                      ),
                    ),
                  );
                  closed = true;
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpUntil(tester, () => closed);

    expect(tester.takeException(), isNull);
    expect(closed, isTrue);
    expect(library.isEmpty, isTrue);
  });

  testWidgets('nothing readable is an error the user can retry', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final library = LocalLibrary();
    await library.load();

    await tester.pumpWidget(
      _harness(
        library: library,
        home: LocalImportScreen(
          importer: importer({'/music/a.mp3': null}, picked: ['/music/a.mp3']),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpUntil(
      tester,
      () => find.text('Import failed').evaluate().isNotEmpty,
    );

    expect(find.text('Import failed'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
    expect(library.isEmpty, isTrue);
  });

  testWidgets('files that could not be read are listed afterwards', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final library = LocalLibrary();
    await library.load();

    await tester.pumpWidget(
      _harness(
        library: library,
        home: LocalImportScreen(
          importer: importer(
            {'/music/good.mp3': _tags('Good'), '/music/bad.mp3': null},
            picked: ['/music/good.mp3', '/music/bad.mp3'],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpUntil(
      tester,
      () => find.text('Skipped 1 file(s)').evaluate().isNotEmpty,
    );

    expect(find.text('Skipped 1 file(s)'), findsOneWidget);
    expect(find.textContaining('bad.mp3'), findsOneWidget);
    expect(library.count, 1);
  });
}
