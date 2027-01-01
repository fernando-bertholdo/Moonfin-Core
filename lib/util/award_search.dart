import 'search_ranking.dart';

// The library keeps the Oscar winners and nominees in collections named
// "Oscar · Melhor Filme", "Oscar · Direção" and so on. A search that asks for
// the award ("oscar melhor", "oscar direção") opens the one it names, so the
// titles show instead of a row of collection posters.

const _awardWords = {'oscar', 'oscars', 'vencedor', 'vencedores', 'indicado'};
const _fillerWords = {
  'o',
  'a',
  'os',
  'as',
  'do',
  'da',
  'de',
  'dos',
  'das',
  'the',
  'of',
  'best',
  'melhor',
  'melhores',
  'filmes',
};

/// Whether [query] asks for an award rather than a title.
bool queryAsksForAward(String query) =>
    searchWords(query).any(_awardWords.contains);

/// The award collection [query] names, among [names], by index. Each word the
/// query shares with a name counts; with no category word ("oscar melhor"),
/// Best Picture stands for the award. Null when the query asks for no award or
/// no collection is an award one.
int? awardCollectionIndex(String query, List<String> names) {
  if (!queryAsksForAward(query)) return null;
  final typed = searchWords(query)
      .where((w) => !_awardWords.contains(w) && !_fillerWords.contains(w))
      .toList();
  int? best;
  var bestScore = -1 << 30;
  for (var i = 0; i < names.length; i++) {
    final words = searchWords(names[i]);
    if (!words.contains('oscar')) continue;
    var score = 0;
    for (final w in typed) {
      if (words.any((n) => n.startsWith(w))) score += 2;
    }
    final isBestPicture =
        words.contains('filme') && !words.contains('internacional');
    final isWinners = words.any((n) => n.startsWith('vencedor'));
    final wantsWinners = searchWords(query)
        .any((w) => w.startsWith('vencedor'));
    if (typed.isEmpty && (wantsWinners ? isWinners : isBestPicture)) score += 1;
    // Of two names the query matches as well, the shorter one is the category
    // itself ("Ator" over "Ator Coadjuvante").
    score = score * 100 - words.length;
    if (score > bestScore) {
      best = i;
      bestScore = score;
    }
  }
  if (best == null || (typed.isNotEmpty && bestScore < 100)) return null;
  return best;
}
