import 'package:aria/services/billboard_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _html = '''
<div class="o-chart-results-list-row-container">
  <span class="c-label a-icon">1</span>
  <h3 class="c-title">Die With A Smile</h3>
  <span class="a-children-link-color-black">
    <a href="/artist/lady-gaga">Lady Gaga</a> &amp; <a href="/artist/bruno-mars">Bruno Mars</a>
  </span>
  <img data-lazy-src="https://charts.example/one.jpg" />
</div>
<div class="o-chart-results-list-row-container">
  <span class="c-label a-icon">2</span>
  <h3 class="c-title">Birds Of A Feather</h3>
  <span class="a-children-link-color-black"><a href="/artist/billie">Billie Eilish</a></span>
  <img data-lazy-src="https://charts.example/two.jpg" />
</div>
''';

void main() {
  test('parses the published rows in order', () {
    final entries = BillboardCharts.parse(_html);
    expect(entries.length, 2);
    expect(entries.first.rank, 1);
    expect(entries.first.title, 'Die With A Smile');
    expect(entries.first.artist, 'Lady Gaga, Bruno Mars');
    expect(entries.first.imageUrl, 'https://charts.example/one.jpg');
    expect(entries.last.rank, 2);
    expect(entries.last.artist, 'Billie Eilish');
  });

  test(
    'a chart is only held for its ttl, so a new week is picked up',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_html, 200);
      });
      // A ttl of zero makes every fetch a fresh read; the point is that the
      // cached list is not returned forever the way it used to be.
      final charts = BillboardCharts(client: client, ttl: Duration.zero);

      await charts.fetch('hot-100');
      await charts.fetch('hot-100');
      expect(calls, 2);
    },
  );

  test('repeated fetches inside the ttl reuse the cached rows', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response(_html, 200);
    });
    final charts = BillboardCharts(client: client);

    final first = await charts.fetch('hot-100');
    final second = await charts.fetch('hot-100');
    expect(calls, 1);
    expect(second.map((e) => e.title), first.map((e) => e.title));
  });

  test('an unreadable page yields no rows instead of throwing', () async {
    final client = MockClient((request) async => http.Response('nope', 500));
    final charts = BillboardCharts(client: client);
    expect(await charts.fetch('hot-100'), isEmpty);
  });
}
