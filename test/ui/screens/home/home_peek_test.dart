import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_arrivals.dart';
import 'package:moonfin/ui/screens/home/home_peek_stills.dart';
import 'package:shared_preferences/shared_preferences.dart';

AggregatedItem _item(
  String id, {
  String serverId = 'srv',
  Map<String, dynamic> raw = const {},
}) =>
    AggregatedItem(id: id, serverId: serverId, rawData: {...raw});

void main() {
  group('pickTextlessStills', () {
    test('keeps textless backdrops, best voted first, thumbnails preferred', () {
      final stills = pickTextlessStills([
        {'Url': 'https://x/a.jpg', 'ThumbnailUrl': 'https://x/w780/a.jpg', 'Language': null, 'VoteCount': 3},
        {'Url': 'https://x/b.jpg', 'Language': 'en', 'VoteCount': 99},
        {'Url': 'https://x/c.jpg', 'Language': '', 'VoteCount': 10},
        {'Url': 'https://x/d.jpg', 'VoteCount': 10, 'CommunityRating': 7.5},
      ]);
      expect(stills, ['https://x/d.jpg', 'https://x/c.jpg', 'https://x/w780/a.jpg']);
    });

    test('trusts only TheMovieDb, whose textless tag is reliable', () {
      final stills = pickTextlessStills([
        {'Url': 'https://x/fanart.jpg', 'ProviderName': 'Fanart', 'VoteCount': 50},
        {'Url': 'https://x/tmdb.jpg', 'ProviderName': 'TheMovieDb', 'VoteCount': 2},
      ]);
      expect(stills, ['https://x/tmdb.jpg']);
    });

    test('drops duplicates, entries without a url and caps the list', () {
      final images = [
        for (var i = 0; i < 8; i++) {'Url': 'https://x/$i.jpg', 'VoteCount': 8 - i},
        {'Url': 'https://x/0.jpg'},
        {'Language': null},
        'not a map',
      ];
      expect(pickTextlessStills(images, max: 3), [
        'https://x/0.jpg',
        'https://x/1.jpg',
        'https://x/2.jpg',
      ]);
    });
  });

  group('peekStillsTargetId', () {
    test('episodes and seasons borrow the series, Seerr items have none', () {
      expect(peekStillsTargetId(_item('m', raw: {'Type': 'Movie'})), 'm');
      expect(peekStillsTargetId(_item('s', raw: {'Type': 'Series'})), 's');
      expect(
        peekStillsTargetId(_item('e', raw: {'Type': 'Episode', 'SeriesId': 'show'})),
        'show',
      );
      expect(peekStillsTargetId(_item('a', raw: {'Type': 'MusicAlbum'})), isNull);
      expect(
        peekStillsTargetId(_item('m', serverId: 'seerr', raw: {'Type': 'Movie'})),
        isNull,
      );
    });
  });

  group('HomeArrivals', () {
    late UserPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      prefs = UserPreferences(store);
      HomeArrivals.resetForTests();
    });

    AggregatedItem watchlist(String id, {int status = 5, String? addedAt}) => _item(
          id,
          serverId: 'seerr',
          raw: {'Type': 'Movie', 'SeerrStatus': status, 'SeerrMediaAddedAt': ?addedAt},
        );

    test('the first visit marks nothing and records the visit', () {
      expect(HomeArrivals.since(prefs), isNull);
      expect(prefs.get(UserPreferences.homeArrivalsLastVisit), isNotEmpty);
      // Read once per app session.
      expect(HomeArrivals.since(prefs), isNull);
    });

    test('marks titles that became playable after the last visit', () {
      final since = DateTime.utc(2026, 12, 10);
      final opened = <String>{};
      expect(
        HomeArrivals.isArrival(watchlist('new', addedAt: '2026-12-11T10:00:00.000Z'), since, opened),
        isTrue,
      );
      expect(
        HomeArrivals.isArrival(watchlist('old', addedAt: '2026-12-01T10:00:00.000Z'), since, opened),
        isFalse,
      );
      expect(
        HomeArrivals.isArrival(watchlist('pending', status: 3, addedAt: '2026-12-11T10:00:00.000Z'), since, opened),
        isFalse,
      );
      expect(HomeArrivals.isArrival(watchlist('nodate'), since, opened), isFalse);
      expect(
        HomeArrivals.isArrival(watchlist('new', addedAt: '2026-12-11T10:00:00.000Z'), null, opened),
        isFalse,
      );
    });

    test('opening a title drops its badge', () {
      final item = watchlist('new', addedAt: '2026-12-11T10:00:00.000Z');
      HomeArrivals.markOpened(prefs, item);
      expect(HomeArrivals.opened(prefs), {'new'});
      expect(
        HomeArrivals.isArrival(item, DateTime.utc(2026, 12, 10), HomeArrivals.opened(prefs)),
        isFalse,
      );
    });
  });
}
