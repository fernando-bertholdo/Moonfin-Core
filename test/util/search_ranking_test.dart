import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/viewmodels/search_view_model.dart';
import 'package:moonfin/util/search_ranking.dart';

SeerrDiscoverItem _item(
  int id,
  String mediaType,
  String title,
  String date,
  int votes, {
  List<int> genres = const [],
  String? lang,
}) => SeerrDiscoverItem.fromJson({
  'id': id,
  'mediaType': mediaType,
  if (mediaType == 'movie') 'title': title else 'name': title,
  if (mediaType == 'movie') 'releaseDate': date else 'firstAirDate': date,
  'voteCount': votes,
  'genreIds': genres,
  'originalLanguage': ?lang,
});

void main() {
  test('takes a year and kind words out of the searched text', () {
    final i = SearchIntent.parse('oldboy 2003');
    expect((i.text, i.year), ('oldboy', 2003));
    expect(SearchIntent.parse('série batman').mediaType, 'tv');
    expect(SearchIntent.parse('anime akira').anime, isTrue);
    expect(SearchIntent.parse('1917').text, '1917');
    expect(SearchIntent.parse('filme 2003').text, 'filme 2003');
  });

  test('title tiers', () {
    expect(titleTier('Oldboy', 'oldboy'), 3);
    expect(titleTier('Oldboy: Dias de Vingança', 'oldboy'), 2);
    expect(titleTier('Devoradores de Estrelas', 'devorador estrelas'), 1);
    expect(titleTier('Bom Comportamento', 'ela'), 0);
  });

  test('requests: original Oldboy over the remake, 2022 Batman over the 1966 series', () {
    final oldboy = rankRequestResults([
      _item(1, 'movie', 'Oldboy: Dias de Vingança', '2013-11-27', 2242),
      _item(2, 'movie', 'Oldboy', '2003-11-21', 10523),
    ], SearchIntent.parse('oldboy'));
    expect(oldboy.first.id, 2);
    final batman = rankRequestResults([
      _item(10, 'tv', 'Batman e Robin', '1966-01-12', 635),
      _item(12, 'movie', 'Batman', '2022-03-01', 13064),
    ], SearchIntent.parse('batman'));
    expect(batman.first.id, 12);
  });

  test('a year, a kind or anime in the query picks that version', () {
    expect(
      rankRequestResults([
        _item(1, 'movie', 'Psicose', '1960-06-16', 11544),
        _item(2, 'movie', 'Psicose', '1998-12-04', 1098),
      ], SearchIntent.parse('psicose 1998')).first.id,
      2,
    );
    expect(
      rankRequestResults([
        _item(1, 'movie', 'Fargo', '1996-03-08', 9698),
        _item(2, 'tv', 'Fargo', '2014-04-15', 3579),
      ], SearchIntent.parse('serie fargo')).first.id,
      2,
    );
    expect(
      rankRequestResults([
        _item(1, 'movie', 'Akira', '2016-01-01', 50),
        _item(2, 'movie', 'Akira', '1988-07-16', 40, genres: [16], lang: 'ja'),
      ], SearchIntent.parse('anime akira')).first.id,
      2,
    );
  });

  test('descriptive queries', () {
    expect(queryLooksDescriptive('filme de mafia do coppola'), isTrue);
    expect(queryLooksDescriptive('senhor aneis sociedade'), isFalse);
  });

  group('filters and versions', () {
    test('decade chips only when the titles span more than one', () {
      expect(
        availableSearchFilters([
          (year: 1985, anime: false),
          (year: 1988, anime: false),
        ]),
        isEmpty,
      );
      final filters = availableSearchFilters([
        (year: 2004, anime: false),
        (year: 1985, anime: false),
      ]);
      expect(filters.map((f) => f.id), ['decade:1980', 'decade:2000']);
    });

    test('anime chip when some but not all titles are anime', () {
      final filters = availableSearchFilters([
        (year: 1988, anime: true),
        (year: 1988, anime: false),
      ]);
      expect(filters.map((f) => f.id), ['anime']);
      expect(filters.single.passes((year: 1988, anime: true)), isTrue);
      expect(filters.single.passes((year: 1988, anime: false)), isFalse);
    });

    test('a filter hides what has no decade, like people', () {
      const filter = SearchFilter.decade(2010);
      expect(filter.passes(null), isFalse);
      expect(filter.passes((year: 2013, anime: false)), isTrue);
      expect(filter.passes((year: 2003, anime: false)), isFalse);
    });

    test('remakes fold into the first title of the same name and kind', () {
      final grouped = groupVersions([
        _item(1, 'movie', 'Oldboy', '2003-11-21', 10523),
        _item(2, 'movie', 'Oldboy', '2013-11-27', 2242),
        _item(3, 'tv', 'Oldboy', '2020-01-01', 1),
      ], (SeerrDiscoverItem s) => versionKey(s.mediaType, s.title ?? s.name));
      expect(grouped.map((g) => g.$1.id), [1, 3]);
      expect(grouped.first.$2.map((s) => s.id), [2]);
    });

    test('anime detection', () {
      expect(requestLooksAnime([16, 878], 'ja'), isTrue);
      expect(requestLooksAnime([16], 'en'), isFalse);
      expect(libraryLooksAnime(['Animação', 'Ficção']), isTrue);
      expect(libraryLooksAnime(['Drama']), isFalse);
      expect(yearOfDate('2013-11-27'), 2013);
    });
  });
}
