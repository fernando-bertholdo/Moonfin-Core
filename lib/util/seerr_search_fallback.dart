import 'dart:math' as math;

import 'search_ranking.dart';

// TMDB, behind Seerr, only answers a query when every word is spelled the way
// the title has it: "um contratempo" finds Um Contratempo (2017), but
// "o contratempo", "um contratemp" (still typing) and "um contratenpo" (a slip)
// find nothing. When the query comes back empty it is retried with looser
// versions, and only titles that still look like what was typed are kept.

const _stopWords = {
  // pt
  'a', 'o', 'as', 'os', 'um', 'uma', 'uns', 'umas', 'de', 'do', 'da', 'dos',
  'das', 'e', 'em', 'no', 'na', 'nos', 'nas', 'por', 'para', 'pra', 'com',
  // en
  'the', 'an', 'of', 'and', 'in', 'on', 'to', 'for',
  // es
  'el', 'la', 'los', 'las', 'un', 'una', 'del', 'y',
};

List<String> _meaningful(List<String> words) =>
    words.where((w) => !_stopWords.contains(w)).toList();

/// Edit distance with adjacent swaps, stopping early past [limit].
int _editDistance(String a, String b, int limit) {
  if ((a.length - b.length).abs() > limit) return limit + 1;
  List<int>? prev2;
  var prev = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final row = <int>[i];
    var best = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var value = math.min(
        math.min(prev[j] + 1, row[j - 1] + 1),
        prev[j - 1] + cost,
      );
      if (prev2 != null &&
          i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1]) {
        value = math.min(value, prev2[j - 2] + 1);
      }
      row.add(value);
      best = math.min(best, value);
    }
    if (best > limit) return limit + 1;
    prev2 = prev;
    prev = row;
  }
  return prev[b.length];
}

int _allowedSlips(String word) =>
    word.length >= 8 ? 2 : (word.length >= 4 ? 1 : 0);

/// A typed word matches a title word when it is the same, the start of it
/// (still typing), or one or two letters off (a slip), the start included.
bool wordLooksLike(String typed, String titleWord) {
  if (typed == titleWord || titleWord.startsWith(typed)) return true;
  final slips = _allowedSlips(typed);
  if (slips == 0) return false;
  if (_editDistance(typed, titleWord, slips) <= slips) return true;
  return titleWord.length > typed.length &&
      _editDistance(typed, titleWord.substring(0, typed.length), slips) <=
          slips;
}

/// Every meaningful typed word has to show up in one of the [titles].
bool titlesLookLike(Iterable<String?> titles, String text) {
  final typed = _meaningful(searchWords(text));
  if (typed.isEmpty) return false;
  return titles.whereType<String>().any((title) {
    final titleWords = searchWords(title);
    return typed.every((w) => titleWords.any((tw) => wordLooksLike(w, tw)));
  });
}

/// The looser queries to try, in order, none equal to the one already sent.
List<String> fallbackQueries(String text) {
  final all = searchWords(text);
  final kept = _meaningful(all);
  final tried = {all.join(' ')};
  final out = <String>[];
  void add(String query) {
    if (query.length >= 3 && tried.add(query)) out.add(query);
  }

  // Without the articles: "o contratempo" -> "contratempo".
  add(kept.join(' '));
  // The longest word alone, then its start one letter shorter at a time, so a
  // slip later in the word still finds the title ("contratenpo" -> "contrate")
  // before a short start that matches too many titles for the first page.
  final longest = kept.fold(
    '',
    (String best, w) => w.length > best.length ? w : best,
  );
  if (kept.length > 1) add(longest);
  if (longest.length >= 7) {
    for (
      var len = longest.length - 1;
      len >= math.max(5, longest.length - 6);
      len--
    ) {
      add(longest.substring(0, len));
    }
  }
  return out;
}

/// Runs [search], and when nothing it found looks like what was typed (empty,
/// or only other titles TMDB matched some other way, as for "um contratenpo"),
/// the looser queries one at a time. The close titles they find go first, ahead
/// of whatever the first answer had ([keyOf] keeps them from repeating).
Future<List<T>> searchTolerant<T>(
  String text,
  Future<List<T>> Function(String query) search,
  Iterable<String?> Function(T item) titlesOf, {
  Object Function(T item)? keyOf,
}) async {
  final first = await search(text);
  if (first.any((item) => titlesLookLike(titlesOf(item), text))) return first;
  for (final query in fallbackQueries(text)) {
    List<T> found;
    try {
      found = await search(query);
    } catch (_) {
      continue;
    }
    final close = found
        .where((item) => titlesLookLike(titlesOf(item), text))
        .toList();
    if (close.isNotEmpty) {
      final key = keyOf ?? (T item) => item as Object;
      final seen = close.map(key).toSet();
      return [...close, ...first.where((item) => !seen.contains(key(item)))];
    }
  }
  return first;
}
