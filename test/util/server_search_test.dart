import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/util/person_search.dart';
import 'package:moonfin/util/server_search.dart';

void main() {
  final answer = {
    'Rows': [
      {
        'Id': 'person',
        'Kind': 'person',
        'Title': 'Com Tilda Swinton',
        'Person': {'Name': 'Tilda Swinton', 'TmdbId': 3063, 'Role': 'acting'},
        'Entries': [
          {
            'Item': {'Id': 'a', 'Name': 'Orlando', 'Type': 'Movie'},
          },
          {
            'Seerr': {'id': 5, 'mediaType': 'movie', 'title': 'Suspiria'},
          },
          {'Item': {'Name': 'no id'}},
        ],
      },
      {'Id': 'empty', 'Kind': 'award', 'Title': 'Nada', 'Entries': []},
    ],
  };

  test('reads library cards and titles to request in order', () {
    final rows = parseServerSearchRows(answer, serverId: 'jf');
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.title, 'Com Tilda Swinton');
    expect(row.person?.role, PersonRole.acting);
    expect(row.person?.id, 3063);
    expect(row.entries.first, isA<AggregatedItem>());
    expect(row.entries.last, isA<SeerrDiscoverItem>());
    expect(row.libraryItems.single.id, 'a');
  });

  test('without Seerr only library titles stay', () {
    final rows = parseServerSearchRows(
      answer,
      serverId: 'jf',
      includeSeerr: false,
    );
    expect(rows.single.entries, hasLength(1));
  });
}
