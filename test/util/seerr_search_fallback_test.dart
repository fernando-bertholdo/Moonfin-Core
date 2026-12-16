import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/accent_folding.dart';
import 'package:moonfin/util/seerr_search_fallback.dart';

typedef _Title = ({int id, String title, String? original});

const _contratempo = (
  id: 411088,
  title: 'Um Contratempo',
  original: 'Contratiempo',
);
const _contraOTempo = (id: 2, title: 'Contra o Tempo', original: null);
const _devoradores = (id: 1, title: 'Devoradores de Estrelas', original: null);
const List<_Title> _catalog = [
  _contratempo,
  _contraOTempo,
  _devoradores,
  (id: 3, title: 'Contratempos', original: null),
];

List<String> _words(String s) =>
    foldForSearch(s)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();

// Like TMDB: one word may be the start of a title word; with more words each
// has to be a whole word of the title.
int calls = 0;
Future<List<_Title>> _fakeSearch(String query) async {
  calls++;
  final q = _words(query);
  return _catalog
      .where(
        (t) => [t.title, t.original].whereType<String>().any((name) {
          final tw = _words(name);
          return q.length == 1
              ? tw.any((w) => w.startsWith(q.first))
              : q.every(tw.contains);
        }),
      )
      .toList();
}

Iterable<String?> _titles(_Title t) => [t.title, t.original];

void main() {
  setUp(() => calls = 0);

  group('wordLooksLike', () {
    test('same word, start of the word, a slip', () {
      expect(wordLooksLike('contratempo', 'contratempo'), isTrue);
      expect(wordLooksLike('contratemp', 'contratempo'), isTrue);
      expect(wordLooksLike('contratenpo', 'contratempo'), isTrue);
      expect(wordLooksLike('contratenp', 'contratempo'), isTrue);
      expect(wordLooksLike('estrlas', 'estrelas'), isTrue);
    });
    test('short words need to be exact or a start', () {
      expect(wordLooksLike('it', 'at'), isFalse);
      expect(wordLooksLike('cas', 'casa'), isTrue);
    });
    test('different words stay apart', () {
      expect(wordLooksLike('contratempo', 'contrato'), isFalse);
      expect(wordLooksLike('tempo', 'contra'), isFalse);
    });
  });

  group('titlesLookLike', () {
    test('the original title counts, articles do not have to match', () {
      expect(titlesLookLike(_titles(_contratempo), 'contratiempo'), isTrue);
      expect(titlesLookLike(_titles(_contratempo), 'o contratempo'), isTrue);
    });
    test('every meaningful word has to be there', () {
      expect(titlesLookLike(_titles(_contraOTempo), 'um contratempo'), isFalse);
      expect(
        titlesLookLike(_titles(_devoradores), 'devorador estrlas'),
        isTrue,
      );
    });
  });

  test(
    'fallbackQueries drops articles, then the longest word, then its start',
    () {
      expect(fallbackQueries('o contratempo'), [
        'contratempo',
        'contratemp',
        'contratem',
        'contrate',
        'contrat',
        'contra',
        'contr',
      ]);
      expect(fallbackQueries('devorador estrlas'), [
        'devorador',
        'devorado',
        'devorad',
        'devora',
        'devor',
      ]);
      expect(fallbackQueries('o a'), isEmpty);
    },
  );

  group('searchTolerant', () {
    test('a query that finds something is sent once', () async {
      final found = await searchTolerant(
        'um contratempo',
        _fakeSearch,
        _titles,
      );
      expect(found.map((t) => t.id), [411088]);
      expect(calls, 1);
    });
    for (final query in [
      'o contratempo',
      'um contratemp',
      'um contratenpo',
      'contratempo um',
    ]) {
      test('"$query" still finds Um Contratempo', () async {
        final ids = (await searchTolerant(
          query,
          _fakeSearch,
          _titles,
        )).map((t) => t.id);
        expect(ids, contains(411088));
        expect(ids, isNot(contains(2)));
      });
    }
    test('a slip in a two-word title', () async {
      final found = await searchTolerant(
        'devorador estrlas',
        _fakeSearch,
        _titles,
      );
      expect(found.map((t) => t.id), [1]);
    });
    test('other titles TMDB found for a slip do not stop the retry', () async {
      Future<List<_Title>> noisy(String q) async => q == 'um contratenpo'
          ? [(id: 9, title: 'Tenpo Ichiban', original: null)]
          : _fakeSearch(q);
      final found = await searchTolerant(
        'um contratenpo',
        noisy,
        _titles,
        keyOf: (t) => t.id,
      );
      expect(found.map((t) => t.id), [411088, 3, 9]);
    });
    test('a short start that floods the page is not reached', () async {
      Future<List<_Title>> flood(String q) async => q.length <= 7
          ? [
              for (var i = 0; i < 20; i++)
                (id: 100 + i, title: 'Contrato $i', original: null),
            ]
          : _fakeSearch(q);
      final found = await searchTolerant('um contratenpo', flood, _titles);
      expect(found.first.id, 411088);
    });
    test('nothing close stays empty', () async {
      expect(
        await searchTolerant('xyzzy plugh', _fakeSearch, _titles),
        isEmpty,
      );
    });
  });
}
