import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/repositories/f_hero_picks.dart';

Map<String, dynamic> item(
  String id, {
  String? premiere,
  double? rating,
  bool played = false,
}) => {
  'Id': id,
  'PremiereDate': ?premiere,
  'CommunityRating': ?rating,
  'UserData': {'Played': played},
};

void main() {
  final now = DateTime.utc(2026, 12, 14);
  bool all(Map<String, dynamic> _) => true;

  test('buzz first in trending order, then the best fresh titles', () {
    final picks = FHeroPicks.rank(
      buzzIds: ['b2', 'b1', 'missing'],
      buzzItems: {
        'b1': item('b1', premiere: '2026-11-01'),
        'b2': item('b2', premiere: '2026-10-01'),
      },
      fresh: [
        item('old', premiere: '2020-01-01', rating: 9.5),
        item('f1', premiere: '2026-12-01', rating: 6.0),
        item('f2', premiere: '2026-06-01', rating: 8.0),
        item('b1', premiere: '2026-11-01', rating: 9.0),
      ],
      usable: all,
      now: now,
    );
    expect(picks.map((i) => i['Id']), ['b2', 'b1', 'f2', 'f1']);
  });

  test('watched titles and too much buzz stay out; six at most', () {
    final picks = FHeroPicks.rank(
      buzzIds: [for (var i = 0; i < 8; i++) 'b$i'],
      buzzItems: {
        for (var i = 0; i < 8; i++) 'b$i': item('b$i', played: i == 0),
      },
      fresh: [
        for (var i = 0; i < 5; i++)
          item('f$i', premiere: '2026-11-0${i + 1}', rating: 7),
      ],
      usable: all,
      now: now,
    );
    expect(picks, hasLength(6));
    expect(picks.map((i) => i['Id']).take(4), ['b1', 'b2', 'b3', 'b4']);
    expect(picks.map((i) => i['Id']), isNot(contains('b0')));
  });

  test('unreleased titles are not fresh yet', () {
    final picks = FHeroPicks.rank(
      buzzIds: const [],
      buzzItems: const {},
      fresh: [item('soon', premiere: '2027-02-01', rating: 9)],
      usable: all,
      now: now,
    );
    expect(picks, isEmpty);
  });
}
