// Fork only. The order of "Minha lista", from the homelab companion API.
//
// Seerr keeps its watchlist in insertion order, and the titles that came in
// together in one Letterboxd import all carry the same date. The companion
// works out "most recent first": titles added since the import by their own
// date, then the imported ones in the order Letterboxd holds them. It answers
// {items: [{tmdbId, mediaType, addedAt, source}]}, newest first. Anything
// else (no companion, an older one, a network error) gives null, and the list
// falls back to Seerr's own order, turned around.
import 'package:dio/dio.dart';
import 'package:server_core/server_core.dart';

import 'request_progress.dart' show homelabCompanionPort;

class MyListOrderEntry {
  final int tmdbId;
  final String mediaType;
  final DateTime? addedAt;

  /// 'letterboxd' or 'moonfin' when the companion knows.
  final String? source;

  const MyListOrderEntry({
    required this.tmdbId,
    required this.mediaType,
    this.addedAt,
    this.source,
  });

  String get key => myListKey(mediaType, tmdbId);

  static MyListOrderEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = int.tryParse('${json['tmdbId'] ?? ''}');
    final type = json['mediaType'];
    if (id == null || (type != 'movie' && type != 'tv')) return null;
    final added = json['addedAt'];
    return MyListOrderEntry(
      tmdbId: id,
      mediaType: type as String,
      addedAt: added is String ? DateTime.tryParse(added)?.toLocal() : null,
      source: json['source'] as String?,
    );
  }
}

String myListKey(String? mediaType, Object tmdbId) =>
    '${mediaType == 'tv' ? 'tv' : 'movie'}:$tmdbId';

/// Its own route first; a companion with only the requests route carries the
/// same list there on request.
const _routes = [('/v1/minha-lista', null), ('/v1/pedidos', 'minha_lista')];

Future<List<MyListOrderEntry>?> fetchMyListOrder(
  MediaServerClient client, {
  Dio? dio,
}) async {
  final Uri? server;
  final String? token;
  try {
    if (client.serverType == ServerType.plex) return null;
    server = Uri.tryParse(client.baseUrl);
    token = client.accessToken;
  } catch (_) {
    return null;
  }
  if (server == null || server.host.isEmpty || token == null || token.isEmpty) {
    return null;
  }
  final http =
      dio ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 10),
          validateStatus: (_) => true,
        ),
      );
  for (final (path, field) in _routes) {
    try {
      final res = await http.getUri<Object?>(
        Uri(
          scheme: server.scheme.isEmpty ? 'http' : server.scheme,
          host: server.host,
          port: homelabCompanionPort,
          path: path,
          queryParameters: field == null ? null : {field: '1'},
        ),
        options: Options(
          headers: {'Authorization': 'MediaBrowser Token="$token"'},
        ),
      );
      final data = res.data;
      if (res.statusCode != 200 || data is! Map) continue;
      final list = field == null ? data['items'] : data[field];
      if (list is! List) continue;
      return [for (final e in list) ?MyListOrderEntry.fromJson(e)];
    } catch (_) {
      // Try the next route.
    }
  }
  return null;
}

/// [items] newest first: those [order] knows in its order, ahead of them any
/// it doesn't (added after the companion looked, so the newest), and without
/// an order Seerr's insertion order turned around. [keyOf] gives an item's
/// [myListKey]; items it gives null for keep their place at the end.
List<T> sortNewestFirst<T>(
  List<T> items,
  List<MyListOrderEntry>? order,
  String? Function(T item) keyOf,
) {
  final reversed = items.reversed.toList();
  if (order == null || order.isEmpty) return reversed;
  final rank = <String, int>{
    for (var i = 0; i < order.length; i++) order[i].key: i,
  };
  final unknown = <T>[];
  final known = <(int, T)>[];
  final rest = <T>[];
  for (final item in reversed) {
    final key = keyOf(item);
    final r = key == null ? null : rank[key];
    if (key == null) {
      rest.add(item);
    } else if (r == null) {
      unknown.add(item);
    } else {
      known.add((r, item));
    }
  }
  known.sort((a, b) => a.$1.compareTo(b.$1));
  return [...unknown, for (final k in known) k.$2, ...rest];
}
