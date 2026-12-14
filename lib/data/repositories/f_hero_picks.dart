import 'dart:math' as math;

/// Fork (Home F): which titles the hero features. Two sources, in order:
///
/// * Buzz: titles in the library that the wider world is watching now, in
///   the order Seerr's trending list (TMDB, this week) gives them.
/// * Fresh: recent releases in the library, best rated first, a newer one
///   counting for more.
///
/// Anything already watched is left out, and so is anything the caller can't
/// show (no backdrop, a blocked rating).
class FHeroPicks {
  const FHeroPicks._();

  /// How many of the six slots buzz can take, so fresh titles always get in.
  static const maxBuzz = 4;

  /// How far back a release still counts as fresh.
  static const freshWindow = Duration(days: 540);

  static bool isWatched(Map<String, dynamic> item) {
    final data = item['UserData'];
    return data is Map && data['Played'] == true;
  }

  static DateTime? premiereOf(Map<String, dynamic> item) {
    final raw = item['PremiereDate'];
    return raw is String ? DateTime.tryParse(raw) : null;
  }

  /// A fresh title's score: its rating out of ten, plus up to two points for
  /// how recent it is. Unrated titles count as a middling 6.
  static double freshScore(Map<String, dynamic> item, DateTime now) {
    final rating = (item['CommunityRating'] as num?)?.toDouble() ?? 6.0;
    final premiere = premiereOf(item);
    if (premiere == null) return rating;
    final days = now.difference(premiere).inDays.clamp(0, 100000);
    final recency = math.max(0.0, 1 - days / freshWindow.inDays);
    return rating + 2 * recency;
  }

  static List<Map<String, dynamic>> rank({
    required List<String> buzzIds,
    required Map<String, Map<String, dynamic>> buzzItems,
    required List<Map<String, dynamic>> fresh,
    required bool Function(Map<String, dynamic>) usable,
    required DateTime now,
    int max = 6,
  }) {
    final picked = <Map<String, dynamic>>[];
    final seen = <String>{};

    bool take(Map<String, dynamic>? item) {
      if (item == null || picked.length >= max) return false;
      final id = item['Id']?.toString();
      if (id == null || !seen.add(id)) return false;
      if (isWatched(item) || !usable(item)) return false;
      picked.add(item);
      return true;
    }

    var buzz = 0;
    for (final id in buzzIds) {
      if (buzz >= maxBuzz) break;
      if (take(buzzItems[id])) buzz++;
    }

    final ranked = [
      for (final item in fresh)
        if (premiereOf(item) case final p?
            when now.difference(p) <= freshWindow && !p.isAfter(now))
          item,
    ]..sort((a, b) => freshScore(b, now).compareTo(freshScore(a, now)));
    for (final item in ranked) {
      if (picked.length >= max) break;
      take(item);
    }
    return picked;
  }
}
