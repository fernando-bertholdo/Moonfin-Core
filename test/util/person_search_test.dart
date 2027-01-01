import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/util/person_search.dart';

SeerrDiscoverItem person(int id, String name) =>
    SeerrDiscoverItem(id: id, mediaType: 'person', name: name);

SeerrDiscoverItem movie(
  int id,
  String title, {
  String? job,
  String? character,
  String date = '2000-01-01',
  int votes = 0,
  String? poster = '/p.jpg',
}) => SeerrDiscoverItem(
  id: id,
  mediaType: 'movie',
  title: title,
  releaseDate: date,
  voteCount: votes,
  posterPath: poster,
  job: job,
  character: character,
);

void main() {
  group('nameAnswersQuery', () {
    test('a partial name reads as the person', () {
      expect(nameAnswersQuery('Wes Anderson', 'wes and'), isTrue);
      expect(nameAnswersQuery('Wes Anderson', 'anderson'), isTrue);
      expect(nameAnswersQuery('Quentin Tarantino', 'tarantino'), isTrue);
    });
    test('words out of order, extra words or too short do not', () {
      expect(nameAnswersQuery('Wes Anderson', 'anderson wes'), isFalse);
      expect(nameAnswersQuery('Wes Anderson', 'wes and kyra'), isFalse);
      expect(nameAnswersQuery('Wes Anderson', 'w'), isFalse);
      expect(nameAnswersQuery('Wes Anderson', 'wes kyra'), isFalse);
    });
    test('accents do not matter', () {
      expect(nameAnswersQuery('Pedro Almodóvar', 'almodovar'), isTrue);
    });
  });

  group('namedPerson', () {
    test('picks the person after titles that carry the name', () {
      final results = [
        movie(1, 'Wes and Kyra'),
        movie(2, 'Wes Anderson: A Tribute'),
        person(5655, 'Wes Anderson'),
      ];
      expect(namedPerson('wes and', results)?.id, 5655);
    });
    test('one word names a person only when they lead', () {
      expect(namedPerson('nolan', [person(525, 'Christopher Nolan')])?.id, 525);
      expect(
        namedPerson('anderson', [
          movie(1, 'Anderson'),
          person(2, 'Gillian Anderson'),
        ]),
        isNull,
      );
    });
    test('no person, no match', () {
      expect(namedPerson('oldboy', [movie(1, 'Oldboy')]), isNull);
    });
  });

  group('filmographyFor', () {
    test('a director: directed titles newest first, one card per title', () {
      final credits = SeerrPersonCombinedCredits(
        crew: [
          movie(10, 'Rushmore', job: 'Director', date: '1998-09-17'),
          movie(10, 'Rushmore', job: 'Writer', date: '1998-09-17'),
          movie(11, 'Asteroid City', job: 'Director', date: '2023-06-16'),
          movie(11, 'Asteroid City', job: 'Producer', date: '2023-06-16'),
          movie(12, 'Bottle Rocket', job: 'Director', date: '1996-02-21'),
          movie(13, 'Some Produced Film', job: 'Producer', votes: 50),
          movie(14, 'No Poster', job: 'Director', poster: null),
        ],
        cast: [
          movie(
            15,
            'Fantastic Mr. Fox',
            character: 'Weasel (voice)',
            votes: 10,
          ),
          movie(16, 'A Doc', character: 'Self'),
        ],
      );
      expect(roleFromCredits(credits), PersonRole.directing);
      final titles = filmographyFor(credits);
      expect(titles.map((t) => t.id).toList(), [11, 10, 12, 13, 15]);
      expect(titles[0].job, contains('Director'));
      expect(titles[0].job, contains('Producer'));
    });
    test('an actor: roles by votes', () {
      final credits = SeerrPersonCombinedCredits(
        cast: [
          movie(1, 'Small', character: 'A', votes: 5),
          movie(2, 'Big', character: 'B', votes: 900),
        ],
        crew: [movie(3, 'Once', job: 'Director')],
      );
      expect(roleFromCredits(credits), PersonRole.acting);
      expect(filmographyFor(credits).map((t) => t.id).toList(), [2, 1, 3]);
    });
  });
}
