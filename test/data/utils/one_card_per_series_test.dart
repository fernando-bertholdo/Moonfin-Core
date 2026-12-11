import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/utils/one_card_per_series.dart';

const _server = 'https://server';
const _minute = 60 * 10000000;

Map<String, dynamic> _raw(
  String id, {
  String series = 'aot',
  int season = 4,
  int? episode,
  bool played = false,
  int ticks = 0,
  String? lastPlayed,
  String type = 'Episode',
}) => {
  'Id': id,
  'Type': type,
  'SeriesId': series,
  'ParentIndexNumber': season,
  'IndexNumber': episode,
  'UserData': {
    'Played': played,
    'PlaybackPositionTicks': ticks,
    'LastPlayedDate': ?lastPlayed,
  },
};

AggregatedItem _item(Map<String, dynamic> raw) =>
    AggregatedItem(id: raw['Id'] as String, serverId: _server, rawData: raw);

Future<List<String>> _run(
  List<Map<String, dynamic>> row, {
  List<Map<String, dynamic>> played = const [],
  Map<String, Map<String, dynamic>?> after = const {},
  List<String>? asked,
}) async {
  final result = await oneCardPerSeries(
    row.map(_item).toList(),
    recentlyPlayed: played,
    recentlyPlayedServerId: _server,
    episodeAfter: (episode) async {
      asked?.add(episode.id);
      if (!after.containsKey(episode.id)) throw StateError('unexpected');
      final next = after[episode.id];
      return next == null ? null : _item(next);
    },
  );
  return result.map((item) => item.id).toList();
}

void main() {
  // The case behind the change: autoplay ran 17 to 23 overnight, then the
  // viewer went back, finished 17 and stopped early in 18.
  final e17 = _raw(
    'e17',
    episode: 17,
    played: true,
    lastPlayed: '2026-12-10T22:11:00Z',
  );
  final e18 = _raw(
    'e18',
    episode: 18,
    played: true,
    ticks: 75 * 10000000,
    lastPlayed: '2026-12-10T22:14:00Z',
  );
  final e22 = _raw(
    'e22',
    episode: 22,
    played: true,
    lastPlayed: '2026-12-10T10:29:00Z',
  );
  final e23 = _raw(
    'e23',
    episode: 23,
    ticks: 7 * _minute,
    lastPlayed: '2026-12-10T10:36:00Z',
  );

  test(
    'a rewatch keeps one card, at the episode after the last finished one',
    () async {
      final asked = <String>[];
      final ids = await _run(
        [e18, e23, _raw('movie', type: 'Movie', series: '')],
        played: [e18, e17, e22],
        after: {'e17': e18},
        asked: asked,
      );
      expect(ids, ['e18', 'movie']);
      expect(asked, ['e17']);
    },
  );

  test('a part watched episode past two minutes is the card', () async {
    final e18Later = {
      ..._raw(
        'e18',
        episode: 18,
        played: true,
        ticks: 5 * _minute,
        lastPlayed: '2026-12-10T22:20:00Z',
      ),
    };
    final ids = await _run([e23, e18Later], played: [e18Later, e17, e22]);
    expect(ids, ['e18']);
  });

  test('the furthest finished episode keeps the server Next Up card', () async {
    final e24 = _raw('e24', episode: 24);
    final e23Done = _raw(
      'e23',
      episode: 23,
      played: true,
      lastPlayed: '2026-12-10T23:00:00Z',
    );
    final asked = <String>[];
    final ids = await _run([e24], played: [e23Done, e22], asked: asked);
    expect(ids, ['e24']);
    expect(asked, isEmpty);
  });

  test(
    'the episode after a rewatched one shows even when marked played',
    () async {
      final e18Done = _raw(
        'e18',
        episode: 18,
        played: true,
        lastPlayed: '2026-12-10T23:00:00Z',
      );
      final e19 = _raw(
        'e19',
        episode: 19,
        played: true,
        lastPlayed: '2026-12-10T09:16:00Z',
      );
      final ids = await _run(
        [e23],
        played: [e18Done, e17, e22, e19],
        after: {'e18': e19},
      );
      expect(ids, ['e19']);
    },
  );

  test('a rewatched finale takes the series off the row', () async {
    final finale = _raw(
      'e28',
      episode: 28,
      played: true,
      lastPlayed: '2026-12-11T00:00:00Z',
    );
    final e30 = _raw(
      'e30',
      episode: 30,
      played: true,
      lastPlayed: '2026-12-10T00:00:00Z',
    );
    final ids = await _run([e23], played: [finale, e30], after: {'e28': null});
    expect(ids, isEmpty);
  });

  test('a failed lookup keeps the series first card', () async {
    final ids = await _run([e18, e23], played: [e18, e17, e22]);
    expect(ids, ['e18']);
  });

  test('other series and movies are left alone', () async {
    final other = _raw(
      'x1',
      series: 'other',
      episode: 3,
      ticks: 10 * _minute,
      lastPlayed: '2026-12-09T00:00:00Z',
    );
    final ids = await _run([_raw('m', type: 'Movie', series: ''), other]);
    expect(ids, ['m', 'x1']);
  });

  test('paging drops episodes of series already on the row', () {
    final shown = [_item(e18)];
    final incoming = [
      _item(e23),
      _item(_raw('x1', series: 'other', episode: 1)),
    ];
    expect(withoutSeriesAlreadyShown(shown, incoming).map((i) => i.id), ['x1']);
  });
}
