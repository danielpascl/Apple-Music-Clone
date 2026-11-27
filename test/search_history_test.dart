import 'package:aria/services/search_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SearchHistory> _loaded([SharedPreferences? prefs]) async {
  final history = SearchHistory(prefs: prefs);
  await history.load();
  return history;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a fresh store is empty and ready after loading', () async {
    final history = await _loaded();

    expect(history.isReady, isTrue);
    expect(history.isEmpty, isTrue);
    expect(history.entries, isEmpty);
  });

  test('the newest term comes first', () async {
    final history = await _loaded();

    await history.add('bernadya');
    await history.add('tulus');

    expect(history.entries, ['tulus', 'bernadya']);
  });

  test('a repeated term moves to the top instead of duplicating', () async {
    final history = await _loaded();

    await history.add('bernadya');
    await history.add('tulus');
    await history.add('Bernadya');

    // Case-insensitive: typing the same name in another case is the same term.
    expect(history.entries, ['Bernadya', 'tulus']);
  });

  test('surrounding whitespace is trimmed and blanks are ignored', () async {
    final history = await _loaded();

    await history.add('  tulus  ');
    await history.add('   ');
    await history.add('');

    expect(history.entries, ['tulus']);
  });

  test('only the ten most recent terms are kept', () async {
    final history = await _loaded();

    for (var i = 0; i < 14; i++) {
      await history.add('q$i');
    }

    expect(history.entries, hasLength(10));
    expect(history.entries.first, 'q13');
    expect(history.entries.last, 'q4');
  });

  test('removing a term matches case-insensitively', () async {
    final history = await _loaded();
    await history.add('Bernadya');
    await history.add('tulus');

    await history.remove('bernadya');

    expect(history.entries, ['tulus']);
  });

  test('removing an absent term leaves the list alone', () async {
    final history = await _loaded();
    await history.add('tulus');

    await history.remove('nobody');

    expect(history.entries, ['tulus']);
  });

  test('clearing empties the store and the disk', () async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _loaded(prefs);
    await history.add('tulus');
    await history.add('bernadya');

    await history.clear();

    expect(history.isEmpty, isTrue);
    expect(prefs.getString('aria.searchHistory'), '[]');
  });

  test('a saved history survives a restart', () async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _loaded(prefs);
    await history.add('tulus');
    await history.add('bernadya');

    final reloaded = await _loaded(prefs);

    expect(reloaded.entries, ['bernadya', 'tulus']);
  });

  test('unreadable data is ignored rather than thrown', () async {
    SharedPreferences.setMockInitialValues({
      'aria.searchHistory': '{not json',
    });

    final history = await _loaded();

    expect(history.isEmpty, isTrue);
    expect(history.isReady, isTrue);
  });
}
