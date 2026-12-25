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

/// Where a request stands. The steps the viewer sees: in the queue, being
/// prepared, waiting for the subtitle (films only), ready. Older servers sent five finer steps; they map onto
/// these three (an item merely queued used to be reported as "busca").
enum RequestStage {
  queued('fila'),
  preparing('preparo'),

  /// Playable, but its Portuguese subtitle is still on the way.
  subtitle('legenda'),
  ready('pronto'),
  comingSoon('em_breve'),
  needsAttention('atencao');

  const RequestStage(this.wire);
  final String wire;

  static RequestStage fromWire(Object? s) => switch (s) {
    'pedido' || 'busca' => queued,
    'biblioteca' => preparing,
    _ => RequestStage.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => queued,
    ),
  };

  /// The steps the progress bar walks through, ready being the last.
  static const steps = [queued, preparing, ready];
  static const stepsWithSubtitle = [queued, preparing, subtitle, ready];

  bool get isOpen => this != ready;
}

/// What is really happening while a request is being prepared, when known.
enum RequestStep {
  searching('procurando'),
  downloading('baixando'),
  arriving('biblioteca'),

  /// A stand-in arrived first; the chosen version is replacing it.
  swapping('trocando');

  const RequestStep(this.wire);
  final String wire;

  static RequestStep? fromWire(Object? s) {
    for (final e in values) {
      if (e.wire == s) return e;
    }
    return null;
  }

  String get label => switch (this) {
    searching => 'Procurando uma versão',
    downloading => 'Baixando na nuvem',
    arriving => 'Adicionando à biblioteca',
    swapping => 'Trocando pela versão escolhida',
  };
}

class RequestProgress {
  final String id;
  final bool isTv;
  final int tmdbId;
  final String title;
  final RequestStage stage;
  final RequestStep? step;
  final String text;
  final String? detail;

  /// 0..1 only while a download is measured, null otherwise. Never guessed.
  final double? fraction;

  /// The version chosen at request time, in plain words ("1080p HEVC · 5 GB").
  final String? version;

  /// The current step is taking longer than usual.
  final bool slow;
  final bool hasPortugueseSubtitle;

  /// Ready, but the search for a Portuguese subtitle found none.
  final bool subtitleMissing;

  /// Whether the subtitle is a step of its own for this request.
  final bool hasSubtitleStep;
  final Map<RequestStage, DateTime> times;

  /// When the request was made.
  final DateTime? requestedAt;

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
    this.step,
    this.version,
    this.slow = false,
    this.hasSubtitleStep = false,
    this.subtitleMissing = false,
    this.requestedAt,
  });

  static RequestProgress? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['pedido_id'];
    final tmdb = int.tryParse('${json['tmdb'] ?? ''}');
    if (id is! String || tmdb == null) return null;
    final times = <RequestStage, DateTime>{};
    DateTime? requestedAt;
    final raw = json['horarios'];
    if (raw is Map) {
      DateTime? at(String k) {
        final v = raw[k];
        return v is String ? DateTime.tryParse(v)?.toLocal() : null;
      }

      requestedAt = at('pedido');
      // New servers say when the queue began ("fila"); old ones only had the
      // request itself (their "busca" also meant merely queued).
      final queued = at('fila') ?? at('busca') ?? requestedAt;
      final preparing = at('preparo') ?? at('biblioteca');
      final ready = at('pronto');
      if (queued != null) times[RequestStage.queued] = queued;
      if (preparing != null) times[RequestStage.preparing] = preparing;
      if (ready != null) times[RequestStage.ready] = ready;
    }
    // "fase" is the new three-step field; "etapa" is kept for older apps.
    final etapa = json['fase'] ?? json['etapa'];
    final p = json['progresso'];
    // Sent apart from "fase", which older apps would not understand.
    final awaitingSubtitle = etapa == 'pronto' && json['legenda'] == 'buscando';
    final completed = raw is Map ? raw['completo'] : null;
    if (awaitingSubtitle || completed is String) {
      final playable = times.remove(RequestStage.ready);
      if (playable != null) times[RequestStage.subtitle] = playable;
      final done = completed is String ? DateTime.tryParse(completed) : null;
      if (done != null) times[RequestStage.ready] = done.toLocal();
    }
    final v = json['versao'];
    return RequestProgress(
      id: id,
      isTv: json['tipo'] == 'show' || json['tipo'] == 'tv',
      tmdbId: tmdb,
      title: (json['titulo'] as String?) ?? '',
      stage: awaitingSubtitle
          ? RequestStage.subtitle
          : RequestStage.fromWire(etapa),
      hasSubtitleStep: json['etapa_legenda'] == true,
      subtitleMissing: json['legenda'] == 'nao_veio',
      step:
          RequestStep.fromWire(json['passo']) ??
          (etapa == 'biblioteca' ? RequestStep.arriving : null),
      text: (json['texto'] as String?) ?? '',
      detail: json['detalhe'] as String?,
      fraction: p is num ? p.toDouble().clamp(0.0, 1.0) : null,
      version: v is String && v.trim().isNotEmpty ? v.trim() : null,
      slow: json['lento'] == true,
      hasPortugueseSubtitle: json['legenda_ptbr'] == true,
      times: times,
      requestedAt: requestedAt,
    );
  }

  List<RequestStage> get steps =>
      hasSubtitleStep ? RequestStage.stepsWithSubtitle : RequestStage.steps;

  /// Since when the request is in its current step.
  DateTime? get since => times[stage];

  /// Whether the ring and bar can show a real amount: done, or a measured
  /// download. Otherwise they show that something is going on, not how much.
  bool get isMeasured => stage == RequestStage.ready || fraction != null;

  /// How far along the whole request is, 0..1, counting only what is known:
  /// finished steps, plus a measured download. Never a guessed middle.
  double get overall {
    if (stage == RequestStage.ready) return 1;
    final i = steps.indexOf(stage);
    if (i < 0) return 0;
    return ((i + (fraction ?? 0)) / (steps.length - 1)).clamp(0.0, 1.0);
  }

  String get displayTitle => title.isEmpty ? 'Pedido' : title;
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

/// Goes up each time this app sends a request, so the progress service asks for
/// it right away instead of waiting for its idle turn, up to two minutes later.
final requestsSent = ValueNotifier<int>(0);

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
      _client = client ?? (() => GetIt.instance<MediaServerClient>()) {
    requestsSent.addListener(_onSent);
  }

  static const activeInterval = Duration(seconds: 20);
  static const idleInterval = Duration(minutes: 2);

  /// Just after a request was sent, while it isn't listed yet.
  static const sentInterval = Duration(seconds: 3);
  static const sentFor = Duration(seconds: 45);

  DateTime? _sentAt;
  Set<String> _knownWhenSent = const {};

  void _onSent() {
    _sentAt = DateTime.now();
    _knownWhenSent = {for (final r in _requests) r.id};
    unawaited(refresh());
  }

  bool get _awaitingSent {
    final at = _sentAt;
    if (at == null) return false;
    if (DateTime.now().difference(at) > sentFor ||
        _requests.any((r) => !_knownWhenSent.contains(r.id))) {
      _sentAt = null;
      return false;
    }
    return true;
  }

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
      if (r.stage != RequestStage.ready ||
          id == null ||
          _started.contains(r.id)) {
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
    _timer = Timer(
      _awaitingSent
          ? sentInterval
          : open.isEmpty
          ? idleInterval
          : activeInterval,
      refresh,
    );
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
    // The minute counts for open requests too, so "há 5 min" keeps up.
    final minute = DateTime.now().minute;
    String key(RequestProgress r) =>
        '${r.id}${r.stage.wire}${r.step?.wire}${r.fraction}${r.slow}'
        '${r.version}${r.hasPortugueseSubtitle}${r.stage.isOpen ? minute : ''}';
    final changed = !listEquals(
      [for (final r in _requests) key(r)],
      [for (final r in list) key(r)],
    );
    _requests = list;
    for (final r in list) {
      final before = _seen[r.id];
      _seen[r.id] = (r.stage, r.hasPortugueseSubtitle);
      // The first answer only sets the baseline, so opening the app doesn't
      // replay a burst of old news.
      if (!_seeded) continue;
      // Waiting for the subtitle is no news: the alert comes when all is ready.
      if (r.stage == RequestStage.subtitle) continue;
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
    requestsSent.removeListener(_onSent);
    _timer?.cancel();
    _events.close();
    super.dispose();
  }
}
