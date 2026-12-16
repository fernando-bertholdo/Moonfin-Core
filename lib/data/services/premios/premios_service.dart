// Fork only (prototype). Awards a title won or was nominated for, from the
// homelab companion API (same host as the media server, port 8097):
//   GET /v1/premios?type=movie&tmdb=680,550 -> {items: {"680": {card, line1, line2, seal}}}
//   GET /v1/premios/680?type=movie          -> the same entry plus groups
// The rows ask for all the titles they show in one batched request; answers
// stay in memory, a title without awards is remembered as empty, and any
// failure simply shows no awards.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../models/aggregated_item.dart';
import '../pedidos/request_progress.dart' show homelabCompanionPort;

class AwardSealText {
  final String top;
  final String main;
  final String sub;
  const AwardSealText(this.top, this.main, this.sub);
}

class AwardGroup {
  final String ceremony;
  final int? year;
  final List<({String name, bool won})> awards;
  const AwardGroup(this.ceremony, this.year, this.awards);
}

class TitleAwards {
  final String card;
  final String line1;
  final String line2;
  final AwardSealText? seal;
  final List<AwardGroup> groups;
  const TitleAwards({
    required this.card,
    required this.line1,
    required this.line2,
    this.seal,
    this.groups = const [],
  });

  static TitleAwards? fromJson(Object? j) {
    if (j is! Map || j['card'] is! String) return null;
    final s = j['seal'];
    final groups = <AwardGroup>[];
    for (final g in (j['groups'] as List?) ?? const []) {
      if (g is! Map) continue;
      groups.add(AwardGroup(
        '${g['ceremony'] ?? ''}',
        g['year'] is int ? g['year'] as int : null,
        [
          for (final a in (g['awards'] as List?) ?? const [])
            if (a is Map) (name: '${a['name']}', won: a['won'] == true),
        ],
      ));
    }
    return TitleAwards(
      card: j['card'] as String,
      line1: '${j['line1'] ?? ''}',
      line2: '${j['line2'] ?? ''}',
      seal: s is Map ? AwardSealText('${s['top'] ?? ''}', '${s['main'] ?? ''}', '${s['sub'] ?? ''}') : null,
      groups: groups,
    );
  }
}

/// Which look the prototype uses: card 'line' | 'merge', drawer 'line' | 'selo'.
/// Set with MOONFIN_PREMIOS_VARIANT=card:drawer at launch (or the web query ?premios=card:drawer).
class AwardsVariant {
  static String card = 'line';
  static String drawer = 'line';
  static void parse(String? v) {
    if (v == null || !v.contains(':')) return;
    final p = v.split(':');
    card = p[0];
    drawer = p[1];
  }
}

class PremiosService extends ChangeNotifier {
  PremiosService._();
  static final PremiosService instance = PremiosService._();

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 8),
    validateStatus: (_) => true,
  ));
  final Map<String, TitleAwards?> _memory = {};
  final Map<String, Future<TitleAwards?>> _full = {};
  final Map<String, Set<String>> _pending = {};
  Timer? _timer;
  bool _unsupported = false;

  static String? keyOf(AggregatedItem item) {
    final tmdb = item.tmdbId ?? item.rawData['_tmdbId']?.toString();
    if (tmdb == null || tmdb.isEmpty) return null;
    final t = item.type;
    final type = (t == 'Series' || t == 'Season' || t == 'Episode' || item.seerrMediaType == 'tv') ? 'tv' : 'movie';
    if (t == 'Episode' || t == 'Season') return null;
    return '$type:$tmdb';
  }

  TitleAwards? awardsFor(AggregatedItem item) {
    final k = keyOf(item);
    return k == null ? null : _memory[k];
  }

  void request(Iterable<AggregatedItem> items) {
    if (_unsupported) return;
    for (final item in items) {
      final k = keyOf(item);
      if (k == null || _memory.containsKey(k)) continue;
      final i = k.indexOf(':');
      _pending.putIfAbsent(k.substring(0, i), () => <String>{}).add(k.substring(i + 1));
    }
    if (_pending.isEmpty) return;
    _timer ??= Timer(const Duration(milliseconds: 120), _flush);
  }

  ({Uri base, String token})? _base() {
    try {
      final client = GetIt.instance<MediaServerClient>();
      if (client.serverType == ServerType.plex) return null;
      final server = Uri.tryParse(client.baseUrl);
      final token = client.accessToken;
      if (server == null || server.host.isEmpty || token == null || token.isEmpty) return null;
      return (
        base: Uri(scheme: server.scheme.isEmpty ? 'http' : server.scheme, host: server.host, port: homelabCompanionPort),
        token: token,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _flush() async {
    _timer = null;
    final batch = Map.of(_pending);
    _pending.clear();
    final b = _base();
    if (b == null) return;
    var changed = false;
    for (final e in batch.entries) {
      final ids = e.value.toList();
      for (var i = 0; i < ids.length; i += 200) {
        final chunk = ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200);
        for (final id in chunk) {
          _memory['${e.key}:$id'] = null; // asked; empty unless the answer says otherwise
        }
        try {
          final res = await _dio.getUri<Object?>(
            b.base.replace(path: '/v1/premios', queryParameters: {'type': e.key, 'tmdb': chunk.join(',')}),
            options: Options(headers: {'Authorization': 'MediaBrowser Token="${b.token}"'}),
          );
          if (res.statusCode == 404) {
            _unsupported = true;
            return;
          }
          final items = res.data is Map ? (res.data as Map)['items'] : null;
          if (items is Map) {
            items.forEach((id, v) {
              final a = TitleAwards.fromJson(v);
              if (a != null) {
                _memory['${e.key}:$id'] = a;
                changed = true;
              }
            });
          }
        } catch (err) {
          debugPrint('premios: $err');
        }
      }
    }
    if (changed) notifyListeners();
  }

  /// The full entry (with every ceremony) for the drawer and the title page.
  Future<TitleAwards?> full(AggregatedItem item) {
    final k = keyOf(item);
    if (k == null || _unsupported) return Future.value(null);
    if (_memory.containsKey(k) && _memory[k] == null) return Future.value(null);
    return _full.putIfAbsent(k, () async {
      final b = _base();
      if (b == null) return null;
      final i = k.indexOf(':');
      try {
        final res = await _dio.getUri<Object?>(
          b.base.replace(path: '/v1/premios/${k.substring(i + 1)}', queryParameters: {'type': k.substring(0, i)}),
          options: Options(headers: {'Authorization': 'MediaBrowser Token="${b.token}"'}),
        );
        if (res.statusCode != 200) return null;
        return TitleAwards.fromJson(res.data);
      } catch (_) {
        return null;
      }
    });
  }
}
