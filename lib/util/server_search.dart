import '../data/models/aggregated_item.dart';
import '../data/services/seerr/seerr_api_models.dart';
import 'person_search.dart';

/// A row the server built for a search: a person's titles, an Oscar category
/// or year, the Oscar categories to pick from, or a genre and a period.
class ServerSearchRow {
  final String id;
  final String kind;
  final String title;

  /// Library titles ([AggregatedItem]) and titles to request
  /// ([SeerrDiscoverItem]), in the order the server put them.
  final List<Object> entries;

  /// The person the row is about, for a "person" row.
  final ({int id, String name, PersonRole role})? person;

  const ServerSearchRow({
    required this.id,
    required this.kind,
    required this.title,
    required this.entries,
    this.person,
  });

  List<AggregatedItem> get libraryItems =>
      entries.whereType<AggregatedItem>().toList();

  List<SeerrDiscoverItem> get requestable =>
      entries.whereType<SeerrDiscoverItem>().toList();
}

/// The rows in the server's answer to /Moonfin/Search/Understand. Titles to
/// request are left out when [includeSeerr] is false, and rows left empty are
/// dropped.
List<ServerSearchRow> parseServerSearchRows(
  Map<String, dynamic> json, {
  required String serverId,
  bool includeSeerr = true,
}) {
  final rows = <ServerSearchRow>[];
  for (final raw in (json['Rows'] as List? ?? const []).whereType<Map>()) {
    final entries = <Object>[];
    for (final e in (raw['Entries'] as List? ?? const []).whereType<Map>()) {
      final item = e['Item'];
      final seerr = e['Seerr'];
      if (item is Map) {
        final data = item.cast<String, dynamic>();
        final id = data['Id']?.toString() ?? '';
        if (id.isEmpty) continue;
        entries.add(AggregatedItem(id: id, serverId: serverId, rawData: data));
      } else if (seerr is Map && includeSeerr) {
        try {
          final parsed = SeerrDiscoverItem.fromJson(seerr.cast<String, dynamic>());
          if (!parsed.isBlacklisted) entries.add(parsed);
        } catch (_) {
          // A title the app can't read is skipped.
        }
      }
    }
    if (entries.isEmpty) continue;
    final p = raw['Person'];
    rows.add(
      ServerSearchRow(
        id: raw['Id']?.toString() ?? '',
        kind: raw['Kind']?.toString() ?? '',
        title: raw['Title']?.toString() ?? '',
        entries: entries,
        person: p is Map && p['TmdbId'] is num
            ? (
                id: (p['TmdbId'] as num).toInt(),
                name: p['Name']?.toString() ?? '',
                role: p['Role'] == 'directing'
                    ? PersonRole.directing
                    : PersonRole.acting,
              )
            : null,
      ),
    );
  }
  return rows;
}
