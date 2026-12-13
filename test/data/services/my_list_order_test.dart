import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/my_list_order.dart';

void main() {
  test('reads the entries it can place and skips the rest', () {
    final e = MyListOrderEntry.fromJson({
      'tmdbId': '42',
      'mediaType': 'tv',
      'addedAt': '2026-12-10T12:00:00Z',
      'source': 'moonfin',
    })!;
    expect(e.key, 'tv:42');
    expect(e.source, 'moonfin');
    expect(e.addedAt, isNotNull);
    expect(
      MyListOrderEntry.fromJson({'tmdbId': 1, 'mediaType': 'person'}),
      isNull,
    );
    expect(MyListOrderEntry.fromJson({'mediaType': 'movie'}), isNull);
  });

  test('without an order the list is Seerr\'s turned around', () {
    expect(sortNewestFirst([1, 2, 3], null, (i) => 'movie:$i'), [3, 2, 1]);
  });

  test('the order wins, and titles it lacks go first as the newest', () {
    final order = [
      const MyListOrderEntry(tmdbId: 2, mediaType: 'movie'),
      const MyListOrderEntry(tmdbId: 1, mediaType: 'movie'),
      const MyListOrderEntry(tmdbId: 3, mediaType: 'movie'),
    ];
    // Seerr's insertion order: 1, 2, 3, then 9 added after the homelab looked.
    expect(sortNewestFirst([1, 2, 3, 9], order, (i) => 'movie:$i'), [
      9,
      2,
      1,
      3,
    ]);
  });

  test('a movie and a show with the same id stay apart', () {
    final order = [
      const MyListOrderEntry(tmdbId: 5, mediaType: 'tv'),
      const MyListOrderEntry(tmdbId: 5, mediaType: 'movie'),
    ];
    expect(sortNewestFirst(['movie', 'tv'], order, (t) => myListKey(t, 5)), [
      'tv',
      'movie',
    ]);
  });
}
