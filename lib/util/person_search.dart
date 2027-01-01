import '../data/services/seerr/seerr_api_models.dart';
import 'search_ranking.dart';
import 'seerr_credits.dart';

// A search for a person's name ("wes and", "christopher nolan") finds the
// person, but the title searches find only titles that carry the name. These
// helpers pick the person the query names and turn their credits into the
// titles the search shows first.

/// Whether [query] reads as [name]: every typed word starts a word of the name,
/// in the name's order, and there are no more typed words than name words.
/// "wes and" and "anderson" answer "Wes Anderson"; "wes kyra" does not.
bool nameAnswersQuery(String name, String query) {
  final typed = searchWords(query);
  final words = searchWords(name);
  if (typed.isEmpty || typed.length > words.length) return false;
  if (typed.any((w) => w.length < 2)) return false;
  var at = 0;
  for (final w in typed) {
    while (at < words.length && !words[at].startsWith(w)) {
      at++;
    }
    if (at == words.length) return false;
    at++;
  }
  return true;
}

/// The person a request search answered with whose name the query reads as.
/// TMDB lists people by popularity, so the first match is the one meant. One
/// word ("nolan", "anderson") names a person only when that person leads the
/// whole answer: otherwise it reads as a title or a surname many people share.
SeerrDiscoverItem? namedPerson(
  String query,
  List<SeerrDiscoverItem> results,
) {
  final oneWord = searchWords(query).length == 1;
  for (var i = 0; i < results.length; i++) {
    final item = results[i];
    if (item.mediaType != 'person') continue;
    if (!nameAnswersQuery(item.name ?? '', query)) continue;
    if (oneWord && i != 0) return null;
    return item;
  }
  return null;
}

/// What a person is mostly known for, from their credits.
enum PersonRole { directing, acting }

/// The person a search names, with the titles it shows for them.
typedef PersonFilmography = ({
  int id,
  String name,
  PersonRole role,
  List<SeerrDiscoverItem> titles,
});

/// A director directs at least three titles; anyone else is read as an actor.
PersonRole roleFromCredits(SeerrPersonCombinedCredits credits) {
  final directed = {
    for (final c in credits.crew)
      if (c.job == 'Director') c.id,
  };
  return directed.length >= 3 ? PersonRole.directing : PersonRole.acting;
}

bool _appearsAsThemselves(SeerrDiscoverItem item) {
  final character = (item.character ?? '').toLowerCase();
  return character.contains('self') || character.contains('si mesm');
}

int _year(SeerrDiscoverItem i) =>
    yearOfDate(i.releaseDate ?? i.firstAirDate) ?? 0;

/// The titles a person search shows first: what a director directed, newest
/// first, then the rest of their films; for an actor, their roles by how many
/// people voted on the title. One card per title, with the jobs joined, and
/// only titles with a poster. At most [limit].
List<SeerrDiscoverItem> filmographyFor(
  SeerrPersonCombinedCredits credits, {
  int limit = 30,
}) {
  final role = roleFromCredits(credits);
  bool shown(SeerrDiscoverItem i) =>
      i.posterPath != null && (i.mediaType == 'movie' || i.mediaType == 'tv');
  final crew = groupSeerrCredits(
    credits.crew.where(shown).toList(),
    isCrew: true,
  );
  final cast = groupSeerrCredits(
    credits.cast.where((i) => shown(i) && !_appearsAsThemselves(i)).toList(),
    isCrew: false,
  );
  final seen = <String>{};
  bool first(SeerrDiscoverItem i) => seen.add('${i.mediaType}:${i.id}');
  int byVotes(SeerrDiscoverItem a, SeerrDiscoverItem b) =>
      (b.voteCount ?? 0).compareTo(a.voteCount ?? 0);
  final List<SeerrDiscoverItem> ordered;
  if (role == PersonRole.directing) {
    final directed =
        crew.where((i) => (i.job ?? '').contains('Director')).toList()
          ..sort((a, b) => _year(b).compareTo(_year(a)));
    ordered = [
      ...directed,
      ...(crew.where((i) => !directed.contains(i)).toList()..sort(byVotes)),
      ...(cast.toList()..sort(byVotes)),
    ];
  } else {
    ordered = [
      ...(cast.toList()..sort(byVotes)),
      ...(crew.toList()..sort(byVotes)),
    ];
  }
  return ordered.where(first).take(limit).toList();
}
