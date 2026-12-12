import 'dart:math';

import 'accent_folding.dart';

/// Light query understanding and ranking for search, all done on the device
/// with no extra request. A query like "oldboy 2003", "anime akira" or
/// "série batman" carries a year or a kind that the server search would only
/// read as more words to match. Those hints are taken out of the text that is
/// searched and used to order the results instead.
class SearchIntent {
  const SearchIntent(
    this.text, {
    this.year,
    this.mediaType,
    this.anime = false,
  });

  /// What is sent to the servers.
  final String text;
  final int? year;

  /// 'movie' or 'tv', in Seerr's terms.
  final String? mediaType;
  final bool anime;

  static const _movieWords = {
    'filme',
    'filmes',
    'movie',
    'movies',
    'film',
    'pelicula',
  };
  static const _tvWords = {
    'serie',
    'series',
    'tv',
    'show',
    'shows',
    'seriado',
    'novela',
  };
  static const _animeWords = {'anime', 'animes'};
  static final _year = RegExp(r'^(19|20)\d\d$');

  /// Hints are only taken out while other words remain, so a title that is
  /// just "1917" or "Anime" is still searched as typed.
  factory SearchIntent.parse(String query) {
    final raw = query.trim();
    final tokens = raw
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.length < 2) return SearchIntent(raw);
    int? year;
    String? mediaType;
    var anime = false;
    final kept = <String>[];
    for (final token in tokens) {
      final folded = searchWords(token).join();
      if (year == null && _year.hasMatch(folded)) {
        year = int.parse(folded);
      } else if (mediaType == null && _movieWords.contains(folded)) {
        mediaType = 'movie';
      } else if (mediaType == null && _tvWords.contains(folded)) {
        mediaType = 'tv';
      } else if (!anime && _animeWords.contains(folded)) {
        anime = true;
      } else {
        kept.add(token);
      }
    }
    // Everything was a hint ("filme 2003"), so search the query as typed.
    if (kept.isEmpty) return SearchIntent(raw);
    return SearchIntent(
      kept.join(' '),
      year: year,
      mediaType: mediaType,
      anime: anime,
    );
  }
}

List<String> searchWords(String text) =>
    foldForSearch(text)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();

/// How well a title answers the searched text: 3 the same title, 2 the title
/// starts with it, 1 every searched word is in the title, 0 none of that (a
/// match on the overview, the cast or a typo).
int titleTier(String? title, String text) {
  final q = searchWords(text);
  final t = searchWords(title ?? '');
  if (q.isEmpty || t.isEmpty) return 0;
  final qs = q.join(' ');
  final ts = t.join(' ');
  if (ts == qs) return 3;
  if (ts.startsWith('$qs ')) return 2;
  bool hit(String word) =>
      t.any((tw) => tw == word || (word.length >= 3 && tw.startsWith(word)));
  return q.every(hit) ? 1 : 0;
}

int bestTitleTier(Iterable<String?> titles, String text) =>
    titles.fold(0, (best, title) => max(best, titleTier(title, text)));

const _animationGenre = 16;

/// The title tier leads, then the hints the query carried, then how many
/// people voted on the title. Votes settle "oldboy" (10k votes for 2003, 2k
/// for the 2013 remake) and "batman" (the 1966 series had come first).
double requestScore({
  required List<String?> titles,
  required String? mediaType,
  required String? date,
  required int? voteCount,
  required List<int> genreIds,
  required String? originalLanguage,
  required SearchIntent intent,
}) {
  var score = bestTitleTier(titles, intent.text) * 100.0;
  final year = date != null && date.length >= 4
      ? int.tryParse(date.substring(0, 4))
      : null;
  if (intent.year != null &&
      (year == intent.year ||
          searchWords(titles.first ?? '').contains('${intent.year}'))) {
    score += 150;
  }
  if (intent.mediaType != null && mediaType == intent.mediaType) score += 60;
  if (intent.anime &&
      genreIds.contains(_animationGenre) &&
      originalLanguage == 'ja') {
    score += 60;
  }
  score += min(50, log((voteCount ?? 0) + 1) / ln10 * 12);
  return score;
}

/// Sorts by [score], highest first, keeping the incoming order on ties.
List<T> rankBy<T>(Iterable<T> items, double Function(T) score) {
  final indexed =
      items
          .toList()
          .asMap()
          .entries
          .map((e) => (e.key, e.value, score(e.value)))
          .toList()
        ..sort((a, b) {
          final byScore = b.$3.compareTo(a.$3);
          return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
        });
  return [for (final entry in indexed) entry.$2];
}

/// Four words or more read as a description ("filme de mafia do coppola"),
/// where smart search leads. A shorter query is usually a title.
bool queryLooksDescriptive(String text) =>
    text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length >= 4;
