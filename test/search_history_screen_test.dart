import 'dart:convert';

import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/search_history.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/search_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

/// Every search request the screen makes, in order.
final _searches = <String>[];

MockClient _client() => MockClient((req) async {
  if (req.url.path.endsWith('/search')) {
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    _searches.add((body['query'] as String?) ?? '');
  }
  return _json({
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {'contents': <Object>[]},
              },
            },
          },
        ],
      },
    },
  });
});

Widget _harness(YtMusicApi api, SearchHistory history) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<PlayerController>(
      create: (_) => PlayerController(api: api),
    ),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
    ChangeNotifierProvider<SearchRouter>(create: (_) => SearchRouter()),
    ChangeNotifierProvider<SearchHistory>.value(value: history),
  ],
  child: const CupertinoApp(home: SearchScreen()),
);

void main() {
  setUp(() {
    _searches.clear();
    SharedPreferences.setMockInitialValues({});
  });

  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<SearchHistory> loaded([List<String> terms = const []]) async {
    final history = SearchHistory();
    await history.load();
    for (final term in terms) {
      await history.add(term);
    }
    return history;
  }

  testWidgets('a fresh install shows no history section', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    await tester.pumpWidget(_harness(api, await loaded()));
    await tester.pumpAndSettle();

    expect(find.text('Recent Searches'), findsNothing);
    expect(find.text('Browse Categories'), findsOneWidget);
  });

  testWidgets('past searches come back on launch, newest first', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    await tester.pumpWidget(
      _harness(api, await loaded(['tulus', 'bernadya'])),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recent Searches'), findsOneWidget);
    expect(find.text('bernadya'), findsOneWidget);
    expect(find.text('tulus'), findsOneWidget);
  });

  testWidgets('tapping a remembered term searches for it again', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    final history = await loaded(['bernadya']);
    await tester.pumpWidget(_harness(api, history));
    await tester.pumpAndSettle();

    await tester.tap(find.text('bernadya'));
    await tester.pumpAndSettle();

    expect(_searches, contains('bernadya'));
    expect(history.entries, ['bernadya']);
  });

  testWidgets('the remove button drops one term', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    final history = await loaded(['tulus', 'bernadya']);
    await tester.pumpWidget(_harness(api, history));
    await tester.pumpAndSettle();

    // One xmark per row, in the order the rows are drawn.
    await tester.tap(find.byIcon(CupertinoIcons.xmark).first);
    await tester.pumpAndSettle();

    expect(history.entries, ['tulus']);
    expect(find.text('bernadya'), findsNothing);
    expect(find.text('Recent Searches'), findsOneWidget);
  });

  testWidgets('Clear empties the section entirely', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    final history = await loaded(['tulus', 'bernadya']);
    await tester.pumpWidget(_harness(api, history));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(history.isEmpty, isTrue);
    expect(find.text('Recent Searches'), findsNothing);
    expect(find.text('Browse Categories'), findsOneWidget);
  });

  testWidgets('submitting a search remembers it', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    final history = await loaded();
    await tester.pumpWidget(_harness(api, history));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(CupertinoSearchTextField), 'tulus');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(history.entries, ['tulus']);
  });

  testWidgets('typing alone never fills the history', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    final history = await loaded();
    await tester.pumpWidget(_harness(api, history));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(CupertinoSearchTextField), 'ber');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    // The debounce ran the search, but a prefix is not a search worth keeping.
    expect(_searches, contains('ber'));
    expect(history.isEmpty, isTrue);
  });
}
