// Fork only. Follows requests through the homelab in the app's own pieces: a
// slot in the clock's capsule, a button and a status chip on the title's page,
// and an alert that drops from the capsule at every step. Several requests
// share the capsule (stacked rings under a count) and one alert per burst.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/pedidos/request_progress.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../floating_notification.dart';
import 'request_summary.dart';

RequestProgressService? _service;

/// The one service the whole app shares. The first call also hooks up the
/// step alerts, so they show once however many widgets listen.
RequestProgressService get requestProgress {
  final existing = _service;
  if (existing != null) return existing;
  final s = RequestProgressService();
  _service = s;
  s.events.listen(_gather);
  return s;
}

/// The right edge of the clock's capsule, so alerts and the timeline hang from
/// it. An edge and not the whole capsule: the follower doesn't hear of a leader
/// that changes width, and the requests pill changes with every step.
final requestIslandLink = LayerLink();

/// The list is open: its own rows already tell the news.
bool _timelineOpen = false;

/// How narrow the list can get before its steps are squeezed.
const _kListWidth = 400.0;

/// The list on screen: how wide the pill's content gets as its header, and the
/// one title it is about when opened from that title's page.
typedef _OpenList = ({double width, int? tmdbId});
final _openList = ValueNotifier<_OpenList?>(null);

/// How wide the pill's content is while the list is closed.
final _slotWidth = ValueNotifier<double>(0);

/// How wide the capsule is (requests pill and clock), so what hangs from it is
/// never narrower and both edges line up.
final _islandWidth = ValueNotifier<double>(0);

/// Tells what hangs from the capsule how wide it is, at every step of its
/// growing and shrinking.
class RequestIslandMeasure extends SingleChildRenderObjectWidget {
  const RequestIslandMeasure({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasure(_islandWidth);
}

class _RequestSlotMeasure extends SingleChildRenderObjectWidget {
  const _RequestSlotMeasure({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasure(_slotWidth);
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this.width);
  final ValueNotifier<double> width;

  @override
  void performLayout() {
    super.performLayout();
    final now = size.width;
    if (now == width.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => width.value = now);
  }
}

const _kOkText = Color(0xFFB9F5D0);

/// One color per step, the same everywhere the step shows.
Color requestStageColor(RequestStage s) => switch (s) {
  RequestStage.queued => const Color(0xFF8FA6C8),
  RequestStage.preparing || RequestStage.subtitle => const Color(0xFF4F8CFF),
  RequestStage.ready => const Color(0xFF34C759),
  RequestStage.comingSoon => const Color(0xFF9AA3B2),
  RequestStage.needsAttention => const Color(0xFFE5883A),
};

const _kSlow = Color(0xFFFFCC66);

/// The request's color: its step's, or amber while it waits longer than usual.
Color requestColor(RequestProgress r) =>
    r.slow && r.stage.isOpen ? _kSlow : requestStageColor(r.stage);

/// The step in a word or two, for chips and cards.
String requestStageShort(RequestStage s) => switch (s) {
  RequestStage.queued => 'Na fila',
  RequestStage.preparing => 'Preparando',
  RequestStage.subtitle => 'Buscando a legenda',
  RequestStage.ready => 'Pronto',
  RequestStage.comingSoon => 'Em breve',
  RequestStage.needsAttention => 'Precisa de atenção',
};

/// "agora", "há 5 min", "há 1 h 10 min".
String requestAgo(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  final m = (now ?? DateTime.now()).difference(t).inMinutes;
  if (m < 1) return 'agora';
  if (m < 60) return 'há $m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? 'há $h h' : 'há $h h $r min';
}

/// What is happening right now, in a few words: "Na fila · há 5 min",
/// "Baixando na nuvem · 42%", "Adicionando à biblioteca", "Pronto · Assistir".
/// Only what the server measured; nothing guessed.
String requestLine(RequestProgress r, {DateTime? now}) {
  switch (r.stage) {
    case RequestStage.ready:
      return 'Pronto · Assistir';
    case RequestStage.queued:
      final ago = requestAgo(r.since, now: now);
      if (ago.isEmpty) return 'Na fila';
      return r.slow
          ? 'Na fila ${ago == 'agora' ? 'agora' : ago}'
          : 'Na fila · $ago';
    case RequestStage.preparing:
      final pct = r.fraction == null
          ? ''
          : ' · ${(r.fraction! * 100).round()}%';
      return '${r.step?.label ?? (r.hasSubtitleStep ? 'Preparando o vídeo' : 'Preparando')}$pct';
    case RequestStage.subtitle:
      return requestStageShort(r.stage);
    case RequestStage.comingSoon:
    case RequestStage.needsAttention:
      return r.text.isEmpty ? requestStageShort(r.stage) : r.text;
  }
}

// ---------------------------------------------------------------------------
// Poster and local title, from Seerr, once per title.

class _Art {
  final String? posterPath;
  final String? title;
  const _Art(this.posterPath, this.title);
}

final _art = <String, _Art>{};
final _artLoading = <String>{};
final _artRetryAt = <String, DateTime>{};
final _artVersion = ValueNotifier<int>(0);

String _artKey(RequestProgress r) => '${r.isTv ? 'tv' : 'movie'}:${r.tmdbId}';

_Art? _artFor(RequestProgress r) {
  final key = _artKey(r);
  final known = _art[key];
  if (known != null) return known;
  final retryAt = _artRetryAt[key];
  if (retryAt != null && DateTime.now().isBefore(retryAt)) return null;
  if (_artLoading.add(key)) unawaited(_loadArt(r, key));
  return null;
}

/// Poster and title come from Seerr. At startup the island can ask before
/// Seerr is registered or signed in, so a miss is retried later instead of
/// being remembered as "no art".
Future<void> _loadArt(RequestProgress r, String key) async {
  try {
    if (!GetIt.instance.isRegistered<SeerrRepository>()) {
      throw StateError('Seerr not ready');
    }
    final repo = GetIt.instance<SeerrRepository>();
    if (r.isTv) {
      final d = await repo.getTvDetails(r.tmdbId);
      _art[key] = _Art(d.posterPath, d.name ?? d.title);
      requestProgress.noteLibraryId(r.id, d.mediaInfo?.jellyfinMediaId);
    } else {
      final d = await repo.getMovieDetails(r.tmdbId);
      _art[key] = _Art(d.posterPath, d.title);
      requestProgress.noteLibraryId(r.id, d.mediaInfo?.jellyfinMediaId);
    }
    _artRetryAt.remove(key);
    _artVersion.value++;
  } catch (_) {
    _artRetryAt[key] = DateTime.now().add(const Duration(seconds: 15));
    Timer(const Duration(seconds: 16), () => _artVersion.value++);
  } finally {
    _artLoading.remove(key);
  }
}

String requestTitle(RequestProgress r) {
  final t = _artFor(r)?.title;
  return t == null || t.isEmpty ? r.displayTitle : t;
}

String? requestPosterUrl(RequestProgress r, {int width = 342}) {
  final p = _artFor(r)?.posterPath;
  return p == null || p.isEmpty ? null : 'https://image.tmdb.org/t/p/w$width$p';
}

// ---------------------------------------------------------------------------

void openRequest(RequestProgress r) {
  appRouter.push(
    Destinations.seerrMedia(
      '${r.tmdbId}',
      mediaType: r.isTv ? 'tv' : 'movie',
      title: requestTitle(r),
    ),
  );
}

/// Whether the capsule already tells that a title is ready, so the server's own
/// "available" banner, matched by its page or by the title in its text, would
/// only repeat it.
bool requestAlreadyTold(String route, String body) {
  final id = RegExp(r'^/seerr/media/(\d+)').firstMatch(route)?.group(1);
  final ready = _service?.visible.where((r) => r.stage == RequestStage.ready);
  return ready?.any(
        (r) =>
            '${r.tmdbId}' == id ||
            (r.title.isNotEmpty && body.startsWith('${r.title} (')) ||
            body.startsWith('${requestTitle(r)} ('),
      ) ??
      false;
}

OverlayEntry? _alertEntry;
Timer? _alertTimer;

void _closeAlert() {
  _alertTimer?.cancel();
  _alertEntry?.remove();
  _alertEntry = null;
}

/// News landing this close together shares one alert.
const _gatherFor = Duration(milliseconds: 2500);
final _gathered = <RequestProgressEvent>[];
Timer? _gatherTimer;

void _gather(RequestProgressEvent e) {
  _gathered.add(e);
  _gatherTimer?.cancel();
  _gatherTimer = Timer(_gatherFor, () {
    final burst = List.of(_gathered);
    _gathered.clear();
    if (_timelineOpen) return;
    // Something ready to play outranks a subtitle that arrived for another.
    if (burst.any((e) => e.becameReady && !e.subtitleArrived)) {
      burst.removeWhere((e) => e.subtitleArrived);
    }
    final group = groupedRequestAlert(burst, requestTitle);
    if (group == null) {
      _alert(burst.last);
    } else {
      _alertGroup(burst, group);
    }
  });
}

/// Several requests at once: one alert with the newest poster and a count,
/// whose button opens the list.
void _alertGroup(
  List<RequestProgressEvent> burst,
  ({String headline, String body, bool allReady}) group,
) {
  final context = appRouter.routerDelegate.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final ids = <String>{};
  final requests = [
    for (final e in burst.reversed)
      if (ids.add(e.request.id)) e.request,
  ];
  final duration = Duration(seconds: group.allReady ? 20 : 8);
  void openList() {
    final ctx = appRouter.routerDelegate.navigatorKey.currentContext;
    if (ctx != null) showRequestTimeline(ctx);
  }

  if (requestIslandLink.leader == null) {
    FloatingNotification.show(
      context,
      group.headline,
      group.body,
      openList,
      icon: group.allReady
          ? Icons.check_circle_outline
          : Icons.downloading_outlined,
      duration: duration,
      actions: [('Ver pedidos', openList)],
    );
    return;
  }
  final overlay = appRouter.routerDelegate.navigatorKey.currentState?.overlay;
  if (overlay == null) return;
  _closeAlert();
  _alertEntry = OverlayEntry(
    builder: (_) => _IslandAlert(
      request: requests.first,
      more: requests.length - 1,
      headline: group.headline,
      body: group.body,
      ready: false,
      onClose: _closeAlert,
    ),
  );
  overlay.insert(_alertEntry!);
  _alertTimer = Timer(duration, _closeAlert);
}

void _alert(RequestProgressEvent e) {
  final context = appRouter.routerDelegate.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final r = e.request;
  final title = requestTitle(r);
  final ready = e.becameReady;
  final String headline;
  final String body;
  if (e.subtitleArrived) {
    headline = 'Legenda em português pronta';
    body = title;
  } else if (ready) {
    headline = '$title está pronto';
    body = r.hasPortugueseSubtitle
        ? 'Já dá para assistir, com legenda em português.'
        : r.isTv
        ? 'Já dá para assistir.'
        : 'Já dá para assistir, ainda sem legenda em português.';
  } else {
    headline = '$title: ${requestLine(r).toLowerCase()}';
    body = r.detail ?? '';
  }
  final duration = Duration(seconds: ready ? 20 : 6);

  // Away from the toolbar, as in the player, the app's own alert stands in.
  if (requestIslandLink.leader == null) {
    FloatingNotification.show(
      context,
      headline,
      body,
      () => openRequest(r),
      icon: ready ? Icons.check_circle_outline : Icons.downloading_outlined,
      duration: duration,
      actions: ready ? [('Assistir agora', () => openRequest(r))] : const [],
    );
    return;
  }
  final overlay = appRouter.routerDelegate.navigatorKey.currentState?.overlay;
  if (overlay == null) return;
  _closeAlert();
  _alertEntry = OverlayEntry(
    builder: (_) => _IslandAlert(
      request: r,
      headline: headline,
      body: body,
      ready: ready,
      onClose: _closeAlert,
    ),
  );
  overlay.insert(_alertEntry!);
  _alertTimer = Timer(duration, _closeAlert);
}

// ---------------------------------------------------------------------------

/// Counts seconds for the rings and bars of something being worked on, about 30
/// times a second (the capsule is always on screen, so not at the display's
/// rate). Still when not [active], out of sight, or with reduced motion.
class RequestMotion extends StatefulWidget {
  final bool active;
  final Widget Function(BuildContext context, ValueListenable<double> seconds)
  builder;

  const RequestMotion({super.key, required this.active, required this.builder});

  @override
  State<RequestMotion> createState() => _RequestMotionState();
}

class _RequestMotionState extends State<RequestMotion> {
  static const _frame = Duration(milliseconds: 33);
  final _seconds = ValueNotifier<double>(0);
  late final AppLifecycleListener _life;
  Timer? _timer;
  bool _shown = true;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onHide: () => _show(false),
      onShow: () => _show(true),
    );
  }

  void _show(bool v) {
    _shown = v;
    if (mounted) _sync();
  }

  void _sync() {
    final run =
        widget.active &&
        _shown &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (!run) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(
        _frame,
        (_) => _seconds.value += _frame.inMilliseconds / 1000,
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(RequestMotion old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _life.dispose();
    _timer?.cancel();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: widget.builder(context, _seconds));
}

/// Being worked on right now, by an amount nobody measures.
bool _spins(RequestProgress r) =>
    r.stage == RequestStage.subtitle ||
    r.stage == RequestStage.preparing && !r.isMeasured;

/// A ring that fills as the request moves, around the poster. Ready, the ring
/// closes in green and a small check sits on its edge, the poster still there.
class RequestProgressRing extends StatelessWidget {
  final RequestProgress request;
  final double size;
  final bool showPoster;

  const RequestProgressRing({
    super.key,
    required this.request,
    this.size = 26,
    this.showPoster = false,
  });

  @override
  Widget build(BuildContext context) {
    final ready = request.stage == RequestStage.ready;
    final color = requestColor(request);
    final measured = request.isMeasured;
    final poster = showPoster ? requestPosterUrl(request, width: 92) : null;
    final stroke = math.max(2.5, size * .1);
    final check = Icon(
      Icons.check_rounded,
      size: poster == null ? size * .5 : size * .3,
      color: Colors.white,
    );
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: request.overall),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => RequestMotion(
              active: _spins(request),
              builder: (context, seconds) => CustomPaint(
                painter: _RingPainter(
                  value,
                  color,
                  stroke,
                  waiting: !measured,
                  seconds: seconds,
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(stroke + 1.5),
            child: poster != null
                ? ClipOval(
                    child: Image.network(
                      poster,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.4),
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  )
                : ready
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                    child: Center(child: check),
                  )
                : null,
          ),
          if (ready && poster != null)
            Positioned(
              right: -size * .06,
              bottom: -size * .06,
              width: size * .44,
              height: size * .44,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF1C1C20),
                    width: math.max(1.5, size * .045),
                  ),
                ),
                child: Center(child: check),
              ),
            ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final Color color;
  final double stroke;

  /// Something is going on but its amount isn't measured: dashes all round,
  /// over the finished part, instead of a guessed fill.
  final bool waiting;

  /// Turns the dashes, a lap every six seconds.
  final ValueListenable<double>? seconds;

  _RingPainter(
    this.value,
    this.color,
    this.stroke, {
    this.waiting = false,
    this.seconds,
  }) : super(repaint: seconds);

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = Colors.white.withValues(alpha: .22),
    );
    if (waiting) {
      const dashes = 16;
      const sweep = math.pi * 2 / dashes;
      final dash = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: .9);
      final turn = (seconds?.value ?? 0) / 6 * math.pi * 2;
      for (var i = 0; i < dashes; i++) {
        canvas.drawArc(
          r,
          turn - math.pi / 2 + i * sweep,
          sweep * .5,
          false,
          dash,
        );
      }
      return;
    }
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value ||
      old.color != color ||
      old.stroke != stroke ||
      old.waiting != waiting ||
      old.seconds != seconds;
}

/// Rebuilds [builder] whenever the requests or their posters change, and
/// starts polling.
class _Listen extends StatefulWidget {
  final Widget Function(BuildContext, RequestProgressService) builder;

  const _Listen({required this.builder});

  @override
  State<_Listen> createState() => _ListenState();
}

class _ListenState extends State<_Listen> {
  late final Listenable _both = Listenable.merge([
    requestProgress,
    _artVersion,
  ]);

  @override
  void initState() {
    super.initState();
    requestProgress.ensureStarted();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _both,
    builder: (context, _) => widget.builder(context, requestProgress),
  );
}

// ---------------------------------------------------------------------------
// The clock's capsule.

/// What the requests pill beside the clock holds: rings, title and step.
/// Several requests stack their rings under a count ("3 a caminho"). An hour
/// after everything finished only the rings stay, for up to a day. While the
/// list is open the pill is its header, as wide as it. Takes no room when
/// there is nothing to show.
class RequestIslandSlot extends StatelessWidget {
  /// Draws the divider that separates it from the clock.
  final bool divider;

  const RequestIslandSlot({super.key, this.divider = true});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_OpenList?>(
      valueListenable: _openList,
      builder: (context, open, _) => _Listen(
        builder: (context, s) => AnimatedSize(
          duration: Duration(milliseconds: open == null ? 420 : 240),
          curve: Curves.easeOutCubic,
          // The rings hold on to the pill's left edge as it moves.
          alignment: Alignment.centerLeft,
          child: open != null ? _header(s, open) : _closed(s),
        ),
      ),
    );
  }

  Widget _header(RequestProgressService s, _OpenList open) {
    final one = open.tmdbId == null ? null : s.forTmdb(open.tmdbId!);
    final list = one == null ? s.visible : [one];
    final lone = list.length == 1 ? list.first : null;
    final at = _hhmm(lone?.requestedAt);
    return SizedBox(
      width: open.width,
      child: Row(
        children: [
          _RingStack(requests: list),
          const SizedBox(width: 10),
          Expanded(
            child: _SlotText(
              title: lone == null ? 'Pedidos' : 'Pedido',
              line: at.isEmpty ? requestsCount(list) : 'Feito às $at',
            ),
          ),
          const Icon(
            Icons.keyboard_arrow_up_rounded,
            size: 20,
            color: Colors.white54,
          ),
        ],
      ),
    );
  }

  Widget _closed(RequestProgressService s) {
    // Always every request the list has, so opening it brings no surprise.
    final list = s.visible;
    if (list.isEmpty) return const SizedBox(height: 1);
    if (s.visibleInCapsule.isEmpty) {
      // After the capsule's hour: just the finished rings, for up to a day.
      return _RequestSlotMeasure(child: _RingStack(requests: list));
    }
    final lead = list.first;
    final summary = requestsSummary(list, requestTitle);
    final allReady = list.every((r) => r.stage == RequestStage.ready);
    return _RequestSlotMeasure(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RingStack(requests: list),
          const SizedBox(width: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: _SlotText(
              title: summary?.title ?? requestTitle(lead),
              line: summary?.line ?? requestLine(lead),
              ready: allReady,
            ),
          ),
          if (divider)
            Container(
              width: 1,
              height: 26,
              margin: const EdgeInsets.only(left: 14, right: 14),
              color: Colors.white.withValues(alpha: .18),
            ),
        ],
      ),
    );
  }
}

class _SlotText extends StatelessWidget {
  final String title;
  final String line;
  final bool ready;

  const _SlotText({
    required this.title,
    required this.line,
    this.ready = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: Text(
            line,
            key: ValueKey(line),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ready ? _kOkText : Colors.white70,
              fontSize: 12,
              height: 1.2,
            ),
          ),
        ),
      ],
    );
  }
}

/// A button that grows and lights up a little under the mouse and gives when
/// pressed, over its whole surface.
class RequestHoverButton extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;

  const RequestHoverButton({
    super.key,
    required this.onTap,
    required this.child,
  });

  @override
  State<RequestHoverButton> createState() => _RequestHoverButtonState();
}

class _RequestHoverButtonState extends State<RequestHoverButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down
            ? .97
            : _hover
            ? 1.03
            : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            color: Colors.white.withValues(alpha: _hover ? .1 : 0),
          ),
          child: widget.child,
        ),
      ),
    ),
  );
}

/// Up to three rings, the newest on top, each tucked under the one before.
class _RingStack extends StatelessWidget {
  final List<RequestProgress> requests;

  const _RingStack({required this.requests});

  static const _size = 34.0;
  static const _step = 20.0;

  @override
  Widget build(BuildContext context) {
    final shown = requests.take(3).toList();
    if (shown.length == 1) {
      return RequestProgressRing(
        request: shown.first,
        size: _size,
        showPoster: true,
      );
    }
    final more = requests.length - shown.length;
    final stack = SizedBox(
      width: _size + _step * (shown.length - 1),
      height: _size,
      child: Stack(
        children: [
          for (var i = shown.length - 1; i >= 0; i--)
            Positioned(
              left: _step * i,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF1C1C20),
                ),
                child: RequestProgressRing(
                  request: shown[i],
                  size: _size,
                  showPoster: true,
                ),
              ),
            ),
        ],
      ),
    );
    if (more <= 0) return stack;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        stack,
        const SizedBox(width: 6),
        Text(
          '+$more',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Something for the capsule to show: requests in view, or finished ones from
/// the last day behind the dot.
bool get hasVisibleRequests =>
    requestProgress.visibleInCapsule.isNotEmpty ||
    requestProgress.visible.isNotEmpty;

/// Glass that hangs from the capsule, as wide as it but at least [width].
class RequestHangingGlass extends StatelessWidget {
  final Widget child;
  final double width;

  const RequestHangingGlass({
    super.key,
    required this.child,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(18));
    return Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder<double>(
        valueListenable: _islandWidth,
        builder: (context, island, child) =>
            SizedBox(width: math.max(width, island), child: child),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .45),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xD61C1C20),
                  borderRadius: radius,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .14),
                  ),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IslandAlert extends StatefulWidget {
  final RequestProgress request;

  /// Other requests in the same alert, counted on the poster.
  final int more;
  final String headline;
  final String body;
  final bool ready;
  final VoidCallback onClose;

  const _IslandAlert({
    required this.request,
    this.more = 0,
    required this.headline,
    required this.body,
    required this.ready,
    required this.onClose,
  });

  @override
  State<_IslandAlert> createState() => _IslandAlertState();
}

class _IslandAlertState extends State<_IslandAlert>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final poster = requestPosterUrl(r, width: 185);
    final anim = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);
    return CompositedTransformFollower(
      link: requestIslandLink,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomRight,
      followerAnchor: Alignment.topRight,
      offset: const Offset(0, 10),
      child: Align(
        alignment: Alignment.topRight,
        child: FadeTransition(
          opacity: _c,
          child: ScaleTransition(
            scale: Tween(begin: .7, end: 1.0).animate(anim),
            alignment: const Alignment(.7, -1),
            child: RequestHangingGlass(
              width: 340,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 56,
                            height: 84,
                            child: poster == null
                                ? ColoredBox(
                                    color: Colors.white10,
                                    child: Center(
                                      child: RequestProgressRing(
                                        request: r,
                                        size: 30,
                                      ),
                                    ),
                                  )
                                : Image.network(poster, fit: BoxFit.cover),
                          ),
                        ),
                        if (widget.more > 0)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: .75),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '+${widget.more}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.headline,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (widget.body.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.body,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              _Pill(
                                label: widget.ready
                                    ? 'Assistir agora'
                                    : widget.more > 0
                                    ? 'Ver pedidos'
                                    : 'Ver andamento',
                                icon: widget.ready
                                    ? Icons.play_arrow_rounded
                                    : null,
                                solid: widget.ready,
                                onTap: () {
                                  widget.onClose();
                                  if (widget.ready) {
                                    openRequest(r);
                                  } else {
                                    final ctx = appRouter
                                        .routerDelegate
                                        .navigatorKey
                                        .currentContext;
                                    if (ctx != null) showRequestTimeline(ctx);
                                  }
                                },
                              ),
                              _Pill(label: 'Fechar', onTap: widget.onClose),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool solid;
  final VoidCallback onTap;

  const _Pill({
    required this.label,
    required this.onTap,
    this.icon,
    this.solid = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = solid ? Colors.black : Colors.white;
    return RequestHoverButton(
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: solid ? Colors.white : Colors.white.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Timeline, hanging from the capsule (or centered when it is not on screen).

void showRequestTimeline(BuildContext context, {int? tmdbId}) {
  _closeAlert();
  final linked = requestIslandLink.leader != null;
  _timelineOpen = true;
  if (linked && _islandWidth.value > 0) {
    _openList.value = (
      width: _slotWidth.value + math.max(0, _kListWidth - _islandWidth.value),
      tmdbId: tmdbId,
    );
  }
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fechar',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, _, _) {
      final sheet = RequestHangingGlass(
        width: _kListWidth,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _TimelineList(tmdbId: tmdbId),
        ),
      );
      if (!linked) return Center(child: sheet);
      return Stack(
        children: [
          CompositedTransformFollower(
            link: requestIslandLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(0, 10),
            child: Align(alignment: Alignment.topRight, child: sheet),
          ),
        ],
      );
    },
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween(
          begin: .96,
          end: 1.0,
        ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        alignment: Alignment.topRight,
        child: child,
      ),
    ),
  ).whenComplete(() {
    _timelineOpen = false;
    _openList.value = null;
  });
}

class _TimelineList extends StatelessWidget {
  final int? tmdbId;

  const _TimelineList({this.tmdbId});

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        var list = s.visible;
        if (tmdbId != null) {
          final one = s.forTmdb(tmdbId!);
          list = one == null ? const [] : [one];
        }
        if (list.isEmpty) {
          return const Text(
            'Nenhum pedido a caminho.',
            style: TextStyle(color: Colors.white70),
          );
        }
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 28,
                      color: Colors.white.withValues(alpha: .1),
                    ),
                  // Among others, what is done needs no steps: just its line.
                  tmdbId == null && list[i].stage == RequestStage.ready
                      ? _ReadyEntry(request: list[i])
                      : _TimelineEntry(request: list[i]),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

String _hhmm(DateTime? t) => t == null
    ? ''
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _TimelineEntry extends StatelessWidget {
  final RequestProgress request;

  const _TimelineEntry({required this.request});

  @override
  Widget build(BuildContext context) {
    final r = request;
    final ready = r.stage == RequestStage.ready;
    final waitingSubtitle = r.stage == RequestStage.subtitle;
    final steps = r.steps;
    final current = steps.indexOf(r.stage);
    final color = requestColor(r);
    final names = [
      'Na fila',
      r.hasSubtitleStep ? 'Vídeo' : 'Preparando',
      if (r.hasSubtitleStep) 'Legenda',
      r.hasSubtitleStep ? 'Pronto' : 'Pronto para assistir',
    ];
    final headline = switch (r.stage) {
      RequestStage.queued =>
        r.requestedAt == null
            ? 'Na fila'
            : 'Na fila · pedido às ${_hhmm(r.requestedAt)}',
      RequestStage.preparing || RequestStage.subtitle => requestLine(r),
      _ => r.text,
    };
    final offPath =
        r.stage == RequestStage.needsAttention ||
        r.stage == RequestStage.comingSoon;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            RequestProgressRing(request: r, size: 40, showPoster: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    requestTitle(r),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    headline,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ready || offPath || r.slow
                          ? color
                          : Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (r.version != null && !ready) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Versão escolhida: ',
                    style: TextStyle(color: Color(0xFF8FB4FF)),
                  ),
                  TextSpan(text: r.version),
                ],
              ),
              style: const TextStyle(fontSize: 11.5, color: Colors.white70),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (!offPath)
          Row(
            children: [
              for (var i = 0; i < names.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _StepCell(
                    name: names[i],
                    time: ready || i < current
                        ? _hhmm(r.times[steps[i]])
                        : i == current
                        ? (r.since == null
                              ? 'agora'
                              : 'desde ${_hhmm(r.since)}')
                        : '',
                    fill: ready || i < current
                        ? 1
                        : i == current
                        ? (r.fraction ?? 0)
                        : 0,
                    striped: !ready && i == current && r.fraction == null,
                    current: !ready && i == current,
                    color: color,
                  ),
                ),
              ],
            ],
          ),
        // Once ready, the line beside Assistir already says how the subtitle is.
        if (r.detail != null && !ready && !waitingSubtitle) ...[
          const SizedBox(height: 12),
          Text(
            r.detail!,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
        if (ready || waitingSubtitle) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              _Pill(
                label: ready ? 'Assistir' : 'Assistir sem legenda',
                icon: Icons.play_arrow_rounded,
                solid: ready,
                onTap: () {
                  Navigator.of(context).maybePop();
                  openRequest(r);
                },
              ),
              if (ready) ...[
                const SizedBox(width: 10),
                Text(
                  'Pronto às ${_hhmm(r.times[RequestStage.ready])}',
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// A finished request in the list: its poster, when it got ready and the button.
class _ReadyEntry extends StatelessWidget {
  final RequestProgress request;

  const _ReadyEntry({required this.request});

  @override
  Widget build(BuildContext context) {
    final r = request;
    final at = _hhmm(r.times[RequestStage.ready]);
    return Row(
      children: [
        RequestProgressRing(request: r, size: 40, showPoster: true),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                requestTitle(r),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                r.subtitleMissing
                    ? r.text
                    : at.isEmpty
                    ? 'Pronto'
                    : 'Pronto às $at',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: requestColor(r),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        _Pill(
          label: 'Assistir',
          icon: Icons.play_arrow_rounded,
          solid: true,
          onTap: () {
            Navigator.of(context).maybePop();
            openRequest(r);
          },
        ),
      ],
    );
  }
}

class _StepCell extends StatelessWidget {
  final String name;
  final String time;
  final double fill;
  final bool current;
  final Color color;

  /// The current step with nothing measured: stripes, not a guessed fill.
  final bool striped;

  const _StepCell({
    required this.name,
    required this.time,
    required this.fill,
    required this.current,
    required this.color,
    this.striped = false,
  });

  @override
  Widget build(BuildContext context) {
    final on = fill > 0 || current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: striped
              ? SizedBox(
                  height: 4,
                  width: double.infinity,
                  child: RequestMotion(
                    active: true,
                    builder: (context, seconds) =>
                        CustomPaint(painter: _StripesPainter(color, seconds)),
                  ),
                )
              : TweenAnimationBuilder<double>(
                  tween: Tween(end: fill),
                  duration: const Duration(milliseconds: 600),
                  builder: (context, v, _) => LinearProgressIndicator(
                    value: v,
                    minHeight: 4,
                    backgroundColor: Colors.white.withValues(alpha: .18),
                    color: color,
                  ),
                ),
        ),
        const SizedBox(height: 6),
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            color: on ? Colors.white : Colors.white54,
            fontWeight: current ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        Text(time, style: const TextStyle(fontSize: 11, color: Colors.white54)),
      ],
    );
  }
}

class _StripesPainter extends CustomPainter {
  final Color color;

  /// Slides the stripes to the right, one every second.
  final ValueListenable<double> seconds;

  _StripesPainter(this.color, this.seconds) : super(repaint: seconds);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = color.withValues(alpha: .35),
    );
    final p = Paint()..color = color;
    const w = 5.0;
    final shift = seconds.value % 1 * w * 2;
    for (var x = shift - size.height - w * 2; x < size.width; x += w * 2) {
      canvas.drawPath(
        Path()
          ..moveTo(x, size.height)
          ..lineTo(x + size.height, 0)
          ..lineTo(x + size.height + w, 0)
          ..lineTo(x + w, size.height)
          ..close(),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_StripesPainter old) =>
      old.color != color || old.seconds != seconds;
}

/// The Seerr status chip, showing the request's step while the homelab has
/// one for this title, and [fallback] otherwise.
class RequestStageChip extends StatelessWidget {
  final int tmdbId;
  final Widget fallback;

  const RequestStageChip({
    super.key,
    required this.tmdbId,
    required this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    if (tmdbId <= 0) return fallback;
    return _Listen(
      builder: (context, s) {
        final r = s.forTmdb(tmdbId);
        if (r == null) return fallback;
        final color = requestColor(r);
        final label = r.stage == RequestStage.ready
            ? 'Pronto para assistir'
            : requestLine(r);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .85),
            border: Border.all(color: color),
            borderRadius: AppRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 16,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: r.overall),
                  duration: const Duration(milliseconds: 600),
                  builder: (context, v, _) => RequestMotion(
                    active: _spins(r),
                    builder: (context, seconds) => CustomPaint(
                      painter: _RingPainter(
                        v,
                        Colors.white,
                        2.4,
                        waiting: !r.isMeasured,
                        seconds: seconds,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Keeps a title's page asking every few seconds while its request is on its
/// way, so a request sent from there shows up quickly, and calls [onChange]
/// when that title's request appears or moves.
class RequestProgressWatcher {
  final int tmdbId;
  final VoidCallback onChange;
  Timer? _timer;
  String? _last;

  RequestProgressWatcher({required this.tmdbId, required this.onChange}) {
    requestProgress.addListener(_check);
    _artVersion.addListener(_check);
    unawaited(requestProgress.refresh());
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      final r = requestProgress.forTmdb(tmdbId);
      if (r == null || r.stage.isOpen) unawaited(requestProgress.refresh());
    });
  }

  void _check() {
    final r = requestProgress.forTmdb(tmdbId);
    final key = r == null
        ? null
        : '${r.stage.wire}${r.step?.wire}${r.fraction}${r.slow}'
              '${_artFor(r)?.title}';
    if (key == _last) return;
    _last = key;
    onChange();
  }

  void dispose() {
    _timer?.cancel();
    requestProgress.removeListener(_check);
    _artVersion.removeListener(_check);
  }
}

/// Lets a request that just went out show up without waiting for the next
/// poll.
void requestProgressNudge() {
  unawaited(
    Future<void>.delayed(const Duration(seconds: 3), requestProgress.refresh),
  );
}
