// Fork only. Follows each Seerr request through the homelab pipeline (search,
// debrid, library) by asking the homelab companion API for a summary per
// request, and tells the viewer when a step changes and when a title is ready.
// The API lives on the media server's host, on its own port, and takes the
// same token.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:server_core/server_core.dart';

/// The port the homelab companion API listens on, next to the media server's.
const int homelabCompanionPort = 8097;

/// Where a request stands, in the words the viewer sees.
enum RequestStage {
  requested('pedido'),
  searching('busca'),
  preparing('preparo'),
  arriving('biblioteca'),
  ready('pronto'),
  comingSoon('em_breve'),
  needsAttention('atencao');

  const RequestStage(this.wire);
  final String wire;

  static RequestStage fromWire(Object? s) => RequestStage.values.firstWhere(
    (e) => e.wire == s,
    orElse: () => RequestStage.requested,
  );

  /// The four steps the progress bar walks through, ready being the end.
  static const steps = [requested, searching, preparing, arriving];

  bool get isOpen => this != ready;
}

class RequestProgress {
  final String id;
  final bool isTv;
  final int tmdbId;
  final String title;
  final RequestStage stage;
  final String text;
  final String? detail;

  /// 0..1 while a download that wasn't cached runs, null otherwise.
  final double? fraction;
  final bool hasPortugueseSubtitle;
  final Map<RequestStage, DateTime> times;

  const RequestProgress({
    required this.id,
    required this.isTv,
    required this.tmdbId,
    required this.title,
    required this.stage,
    required this.text,
    required this.detail,
    required this.fraction,
    required this.hasPortugueseSubtitle,
    required this.times,
  });

  static RequestProgress? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['pedido_id'];
    final tmdb = int.tryParse('${json['tmdb'] ?? ''}');
    if (id is! String || tmdb == null) return null;
    final times = <RequestStage, DateTime>{};
    final raw = json['horarios'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final t = v is String ? DateTime.tryParse(v) : null;
        if (t != null) times[RequestStage.fromWire(k)] = t.toLocal();
      });
    }
    final p = json['progresso'];
    return RequestProgress(
      id: id,
      isTv: json['tipo'] == 'show' || json['tipo'] == 'tv',
      tmdbId: tmdb,
      title: (json['titulo'] as String?) ?? '',
      stage: RequestStage.fromWire(json['etapa']),
      text: (json['texto'] as String?) ?? '',
      detail: json['detalhe'] as String?,
      fraction: p is num ? p.toDouble().clamp(0.0, 1.0) : null,
      hasPortugueseSubtitle: json['legenda_ptbr'] == true,
      times: times,
    );
  }

  /// How far along the whole request is, 0..1, for rings and bars.
  double get overall {
    if (stage == RequestStage.ready) return 1;
    final i = RequestStage.steps.indexOf(stage);
    if (i < 0) return 0;
    final inside = fraction ?? 0.45;
    return ((i + inside) / RequestStage.steps.length).clamp(0.0, 1.0);
  }

  String get displayTitle => title.isEmpty ? 'Seu pedido' : title;
}

/// What a change in a request should tell the viewer, if anything.
class RequestProgressEvent {
  final RequestProgress request;
  final RequestStage? previous;
  final bool subtitleArrived;

  const RequestProgressEvent(
    this.request, {
    this.previous,
    this.subtitleArrived = false,
  });

  bool get becameReady =>
      request.stage == RequestStage.ready && previous != RequestStage.ready;
}

/// Polls the homelab while the app runs. Quick while something is on its way,
/// slow when nothing is, and silent on servers without the companion API.
class RequestProgressService extends ChangeNotifier {
  RequestProgressService({Dio? dio, MediaServerClient Function()? client})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 10),
              validateStatus: (_) => true,
            ),
          ),
      _client = client ?? (() => GetIt.instance<MediaServerClient>());

  static const activeInterval = Duration(seconds: 20);
  static const idleInterval = Duration(minutes: 2);

  final Dio _dio;
  final MediaServerClient Function() _client;
  final _events = StreamController<RequestProgressEvent>.broadcast();

  List<RequestProgress> _requests = const [];
  final Map<String, (RequestStage, bool)> _seen = {};
  bool _seeded = false;
  bool _unsupported = false;
  Timer? _timer;
  bool _polling = false;

  /// Everything the homelab reports, newest request first.
  List<RequestProgress> get requests => _requests;

  /// Requests still on their way.
  List<RequestProgress> get open =>
      _requests.where((r) => r.stage.isOpen).toList(growable: false);

  /// How long a finished request the viewer hasn't started or opened stays
  /// in view: briefly in the clock's capsule, a day in the "A caminho" row.
  static const readyInCapsule = Duration(hours: 1);
  static const readyInRow = Duration(hours: 24);

  final Map<String, String> _libraryIds = {};
  final Set<String> _started = {};
  Set<String>? _dismissed;

  /// What the "A caminho" row and the timeline show: open requests, then the
  /// ones that finished within a day and that the viewer hasn't started or
  /// opened yet.
  List<RequestProgress> get visible => _visible(readyInRow);

  /// What the clock's capsule shows: the same, with finished requests
  /// leaving after an hour.
  List<RequestProgress> get visibleInCapsule => _visible(readyInCapsule);

  List<RequestProgress> _visible(Duration keep) => [
    ...open,
    ..._requests.where(
      (r) =>
          r.stage == RequestStage.ready &&
          (r.times[RequestStage.ready] ?? DateTime(0)).isAfter(
            DateTime.now().subtract(keep),
          ) &&
          !_started.contains(r.id) &&
          !_dismissedSet.contains(r.id),
    ),
  ];

  String get _dismissedKey {
    String user = '';
    try {
      user = _client().userId ?? '';
    } catch (_) {}
    return 'fork_requests_seen_$user';
  }

  PreferenceStore? get _store => GetIt.instance.isRegistered<PreferenceStore>()
      ? GetIt.instance<PreferenceStore>()
      : null;

  Set<String> get _dismissedSet {
    if (_dismissed != null) return _dismissed!;
    try {
      _dismissed = {...?_store?.getStringList(_dismissedKey)};
    } catch (_) {
      _dismissed = {};
    }
    return _dismissed!;
  }

  /// The library copy of a request, once Seerr says where it landed, so the
  /// service can tell when the viewer starts watching it.
  void noteLibraryId(String requestId, String? libraryId) {
    if (libraryId == null || libraryId.isEmpty) return;
    if (_libraryIds[requestId] == libraryId) return;
    _libraryIds[requestId] = libraryId;
    unawaited(_checkStarted());
  }

  /// Opening a title's page counts as having seen its notice: a finished
  /// request for it leaves the capsule and the row. The homelab only lists
  /// the viewer's own requests, so only the one who asked can do this.
  void dismissTitle({int? tmdbId, String? libraryId}) {
    final set = _dismissedSet;
    final fresh = [
      for (final r in _requests)
        if (r.stage == RequestStage.ready &&
            !set.contains(r.id) &&
            ((tmdbId != null && r.tmdbId == tmdbId) ||
                (libraryId != null && _libraryIds[r.id] == libraryId)))
          r.id,
    ];
    if (fresh.isEmpty) return;
    set.addAll(fresh);
    final keep = set.toList();
    try {
      unawaited(
        _store?.setStringList(
          _dismissedKey,
          keep.length > 200 ? keep.sublist(keep.length - 200) : keep,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _checkStarted() async {
    var changed = false;
    for (final r in _requests) {
      final id = _libraryIds[r.id];
      if (r.stage != RequestStage.ready || id == null || _started.contains(r.id)) {
        continue;
      }
      if (!(r.times[RequestStage.ready] ?? DateTime(0)).isAfter(
        DateTime.now().subtract(readyInRow),
      )) {
        continue;
      }
      try {
        final item = await _client().itemsApi.getItem(id);
        final d = item['UserData'];
        if (d is Map &&
            (d['Played'] == true ||
                ((d['PlaybackPositionTicks'] as num?) ?? 0) > 0 ||
                d['LastPlayedDate'] != null)) {
          _started.add(r.id);
          changed = true;
        }
      } catch (_) {}
    }
    if (changed) notifyListeners();
  }

  RequestProgress? forTmdb(int tmdbId) {
    for (final r in _requests) {
      if (r.tmdbId == tmdbId) return r;
    }
    return null;
  }

  Stream<RequestProgressEvent> get events => _events.stream;

  /// Starts polling once. Safe to call from every widget that shows progress.
  void ensureStarted() {
    if (_timer != null || _unsupported || _polling) return;
    unawaited(refresh());
  }

  /// Asks right away, for when the viewer just sent a request.
  Future<void> refresh() async {
    if (_polling) return;
    _polling = true;
    var asked = false;
    try {
      asked = await _poll();
    } finally {
      _polling = false;
      // Without a signed-in server there is nothing to ask yet; the next
      // ensureStarted() tries again instead of leaving a timer running.
      if (asked) {
        _schedule();
      } else {
        _timer?.cancel();
        _timer = null;
      }
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_unsupported) return;
    _timer = Timer(open.isEmpty ? idleInterval : activeInterval, refresh);
  }

  Uri? _base() {
    final Uri? server;
    try {
      final client = _client();
      if (client.serverType == ServerType.plex) return null;
      server = Uri.tryParse(client.baseUrl);
    } catch (_) {
      return null;
    }
    if (server == null || server.host.isEmpty) return null;
    return Uri(
      scheme: server.scheme.isEmpty ? 'http' : server.scheme,
      host: server.host,
      port: homelabCompanionPort,
      path: '/v1/pedidos',
    );
  }

  /// Returns false when there was no server to ask.
  Future<bool> _poll() async {
    final uri = _base();
    final token = _safeToken();
    if (uri == null || token == null) return false;
    try {
      final res = await _dio.getUri<Object?>(
        uri,
        options: Options(
          headers: {'Authorization': 'MediaBrowser Token="$token"'},
        ),
      );
      if (res.statusCode == 404) {
        // A server without the companion API: stop asking.
        _unsupported = true;
        return true;
      }
      final data = res.data;
      if (res.statusCode != 200 || data is! Map) return true;
      final list = <RequestProgress>[
        for (final r in (data['pedidos'] as List?) ?? const [])
          ?RequestProgress.fromJson(r),
      ];
      _apply(list);
    } catch (e) {
      debugPrint('homelab pedidos: $e');
    }
    return true;
  }

  String? _safeToken() {
    try {
      final t = _client().accessToken;
      return t == null || t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void apply(List<RequestProgress> list) => _apply(list);

  void _apply(List<RequestProgress> list) {
    final changed = !listEquals(
      [for (final r in _requests) '${r.id}${r.stage.wire}${r.fraction}${r.hasPortugueseSubtitle}'],
      [for (final r in list) '${r.id}${r.stage.wire}${r.fraction}${r.hasPortugueseSubtitle}'],
    );
    _requests = list;
    for (final r in list) {
      final before = _seen[r.id];
      _seen[r.id] = (r.stage, r.hasPortugueseSubtitle);
      // The first answer only sets the baseline, so opening the app doesn't
      // replay a burst of old news.
      if (!_seeded) continue;
      if (before == null) {
        _events.add(RequestProgressEvent(r));
      } else if (before.$1 != r.stage) {
        _events.add(RequestProgressEvent(r, previous: before.$1));
      } else if (!before.$2 && r.hasPortugueseSubtitle) {
        _events.add(
          RequestProgressEvent(r, previous: r.stage, subtitleArrived: true),
        );
      }
    }
    _seeded = true;
    // A finished request can also leave view just because time passed.
    final shown =
        '${visible.map((r) => r.id).join(',')}|${visibleInCapsule.map((r) => r.id).join(',')}';
    if (changed || shown != _lastShown) notifyListeners();
    _lastShown = shown;
    unawaited(_checkStarted());
  }

  String _lastShown = '';

  @override
  void dispose() {
    _timer?.cancel();
    _events.close();
    super.dispose();
  }
}
