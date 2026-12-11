import '../models/aggregated_item.dart';

/// Below this much progress a part watched episode doesn't move a series'
/// card on its own, so opening an old episode by mistake leaves the card
/// where it was.
const seriesCardMinimumProgress = Duration(minutes: 2);

/// Continue Watching lists every episode left part way, and Next Up adds one
/// more per series, so a series the user jumped around in can fill several
/// cards. This keeps one card per series, chosen by the episode the user
/// played last, not the furthest one:
///
///  * left part way: that episode.
///  * finished: the episode after it, even when that one is already marked
///    played, because going back to an earlier episode says where the viewer
///    wants to pick up.
///
/// Episodes autoplay can run through while nobody is watching end up marked
/// played, and the server's Next Up follows the furthest of them. So when the
/// last played episode is not the furthest one, the card asks [episodeAfter]
/// for the one that follows it. [episodeAfter] returns null when the series
/// has nothing after that episode, and the series then leaves the row. If it
/// throws, the series keeps the first card it already had.
///
/// [recentlyPlayed] holds the raw played episodes of [recentlyPlayedServerId],
/// newest first, as [fetchRecentlyPlayedEpisodeItems] returns them. Items that
/// aren't episodes pass through untouched, and the row keeps its order: the
/// card takes the place of its series' first card.
Future<List<AggregatedItem>> oneCardPerSeries(
  List<AggregatedItem> items, {
  required List<dynamic> recentlyPlayed,
  required String recentlyPlayedServerId,
  required Future<AggregatedItem?> Function(AggregatedItem episode)
  episodeAfter,
}) async {
  final groups = <String, List<AggregatedItem>>{};
  for (final item in items) {
    final key = _seriesKey(item);
    if (key != null) groups.putIfAbsent(key, () => []).add(item);
  }
  if (groups.isEmpty) return items;

  final played = <String, List<AggregatedItem>>{};
  for (final raw in recentlyPlayed) {
    if (raw is! Map<String, dynamic>) continue;
    final item = AggregatedItem(
      id: raw['Id']?.toString() ?? '',
      serverId: recentlyPlayedServerId,
      rawData: raw,
    );
    final key = _seriesKey(item);
    if (key != null && groups.containsKey(key)) {
      played.putIfAbsent(key, () => []).add(item);
    }
  }

  final cards = <String, AggregatedItem?>{};
  await Future.wait(
    groups.entries.map((entry) async {
      cards[entry.key] = await _cardFor(
        entry.value,
        played[entry.key] ?? const [],
        episodeAfter,
      );
    }),
  );

  final placed = <String>{};
  final result = <AggregatedItem>[];
  for (final item in items) {
    final key = _seriesKey(item);
    if (key == null) {
      result.add(item);
    } else if (placed.add(key)) {
      final card = cards[key];
      if (card != null) result.add(card);
    }
  }
  return result;
}

/// Drops the items of [incoming] whose series already has a card in
/// [existing], for rows that page in more items after the first load.
List<AggregatedItem> withoutSeriesAlreadyShown(
  List<AggregatedItem> existing,
  List<AggregatedItem> incoming,
) {
  final shown = existing.map(_seriesKey).whereType<String>().toSet();
  final existingIds = {for (final item in existing) item.id};
  return [
    for (final item in incoming)
      if (existingIds.contains(item.id) ||
          _seriesKey(item) == null ||
          !shown.contains(_seriesKey(item)))
        item,
  ];
}

String? _seriesKey(AggregatedItem item) {
  if (item.type != 'Episode') return null;
  final seriesId = item.seriesId;
  if (seriesId == null || seriesId.isEmpty) return null;
  return '${item.serverId}|$seriesId';
}

String _lastPlayedOf(AggregatedItem item) =>
    item.rawData['UserData']?['LastPlayedDate'] as String? ?? '';

bool _isPartWay(AggregatedItem item) => (item.playbackPositionTicks ?? 0) > 0;

bool _countsOnItsOwn(AggregatedItem item) =>
    !_isPartWay(item) ||
    item.playbackPositionTicks! >=
        seriesCardMinimumProgress.inMicroseconds * 10;

int _byEpisodeOrder(AggregatedItem a, AggregatedItem b) {
  final season = (a.parentIndexNumber ?? 0).compareTo(b.parentIndexNumber ?? 0);
  if (season != 0) return season;
  return (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
}

Future<AggregatedItem?> _cardFor(
  List<AggregatedItem> cards,
  List<AggregatedItem> played,
  Future<AggregatedItem?> Function(AggregatedItem episode) episodeAfter,
) async {
  // The row's copy of an episode is the one to show, so it wins over the
  // played list's copy of the same episode.
  final byId = <String, AggregatedItem>{
    for (final item in played) item.id: item,
    for (final item in cards) item.id: item,
  };
  final watched = byId.values
      .where(
        (item) =>
            _lastPlayedOf(item).isNotEmpty &&
            (item.isPlayed || _isPartWay(item)),
      )
      .toList();
  if (watched.isEmpty) return cards.first;

  final firm = watched.where(_countsOnItsOwn).toList();
  final pool = firm.isNotEmpty ? firm : watched;
  final last = pool.reduce(
    (a, b) => _lastPlayedOf(b).compareTo(_lastPlayedOf(a)) > 0 ? b : a,
  );
  if (_isPartWay(last) && _countsOnItsOwn(last)) return last;
  if (_isPartWay(last) && firm.isEmpty) return last;

  // The last episode played was finished. When it is also the furthest one
  // played, the server's Next Up already points at the one after it.
  final finished = byId.values.where((item) => item.isPlayed).toList();
  final furthest = finished.isEmpty
      ? null
      : finished.reduce((a, b) => _byEpisodeOrder(a, b) >= 0 ? a : b);
  if (furthest?.id == last.id) {
    for (final item in cards) {
      if (!item.isPlayed && !_isPartWay(item)) return item;
    }
  }

  try {
    final next = await episodeAfter(last);
    if (next == null) return null;
    final inRow = cards.where((item) => item.id == next.id);
    if (inRow.isNotEmpty) return inRow.first;
    // Sorted with the rest of the row by when its series was last played.
    final userData = Map<String, dynamic>.from(
      next.rawData['UserData'] as Map? ?? const {},
    )..['LastPlayedDate'] = _lastPlayedOf(last);
    return AggregatedItem(
      id: next.id,
      serverId: next.serverId,
      rawData: {...next.rawData, 'UserData': userData},
    );
  } catch (_) {
    return cards.first;
  }
}
