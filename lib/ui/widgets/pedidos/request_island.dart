// Fork only. Follows requests through the homelab in the app's own pieces: a
// slot in the clock's capsule, a poster row on Home, a button and a status
// chip on the title's page, and an alert that drops from the capsule at every
// step.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/pedidos/request_progress.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../../../util/home_bench.dart';
import '../floating_notification.dart';
import '../media_card.dart';

RequestProgressService? _service;

/// The one service the whole app shares. The first call also hooks up the
/// step alerts, so they show once however many widgets listen.
RequestProgressService get requestProgress {
  final existing = _service;
  if (existing != null) return existing;
  final s = RequestProgressService();
  _service = s;
  s.events.listen(_alert);
  return s;
}

/// Where the clock's capsule sits, so alerts and the timeline hang from it.
final requestIslandLink = LayerLink();

const _kOkText = Color(0xFFB9F5D0);

/// One color per step, the same everywhere the step shows.
Color requestStageColor(RequestStage s) => switch (s) {
  RequestStage.requested => const Color(0xFF9AA3B2),
  RequestStage.searching => const Color(0xFF4F8CFF),
  RequestStage.preparing => const Color(0xFFF0A030),
  RequestStage.arriving => const Color(0xFFA97CFF),
  RequestStage.ready => const Color(0xFF34C759),
  RequestStage.comingSoon => const Color(0xFF9AA3B2),
  RequestStage.needsAttention => const Color(0xFFE5883A),
};

/// "3 de 4" while on its way, nothing once done or off the path.
String? requestStepOf(RequestProgress r) {
  final i = RequestStage.steps.indexOf(r.stage);
  return i < 0 ? null : '${i + 1} de ${RequestStage.steps.length}';
}

/// The step in a word or two, for chips and cards.
String requestStageShort(RequestStage s) => switch (s) {
  RequestStage.requested => 'Pedido',
  RequestStage.searching => 'Procurando',
  RequestStage.preparing => 'Preparando',
  RequestStage.arriving => 'Chegando',
  RequestStage.ready => 'Pronto',
  RequestStage.comingSoon => 'Em breve',
  RequestStage.needsAttention => 'Precisa de atenção',
};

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

OverlayEntry? _alertEntry;
Timer? _alertTimer;

void _closeAlert() {
  _alertTimer?.cancel();
  _alertEntry?.remove();
  _alertEntry = null;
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
        : 'Já dá para assistir. A legenda em português chega em seguida.';
  } else {
    final step = requestStepOf(r);
    headline = '$title: ${r.text.isEmpty ? 'pedido atualizado' : r.text.toLowerCase()}';
    body = [
      if (step != null) 'Etapa $step',
      if (r.detail != null) r.detail!,
    ].join(' · ');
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

/// A ring that fills as the request moves, around the poster, with a check
/// when it is ready.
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
    final color = requestStageColor(request.stage);
    final poster = showPoster ? requestPosterUrl(request, width: 92) : null;
    final stroke = math.max(2.5, size * .1);
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: request.overall),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _RingPainter(value, color, stroke),
          child: Padding(
            padding: EdgeInsets.all(stroke + 1.5),
            child: ready
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Icon(
                        Icons.check_rounded,
                        size: size * .5,
                        color: Colors.white,
                      ),
                    ),
                  )
                : poster == null
                ? null
                : ClipOval(
                    child: Image.network(
                      poster,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.4),
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final Color color;
  final double stroke;

  _RingPainter(this.value, this.color, this.stroke);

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
      old.value != value || old.color != color || old.stroke != stroke;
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
  late final Listenable _both = Listenable.merge([requestProgress, _artVersion]);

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

/// The request part of the clock's capsule: ring, title and step, then a thin
/// divider before the clock. Takes no room when nothing is on its way.
class RequestIslandSlot extends StatelessWidget {
  /// Draws the divider that separates it from the clock.
  final bool divider;

  const RequestIslandSlot({super.key, this.divider = true});

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        final list = s.visibleInCapsule;
        final lead = list.isEmpty ? null : list.first;
        return AnimatedSize(
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerRight,
          child: lead == null
              ? const SizedBox(height: 1)
              : MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => showRequestTimeline(context),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RequestProgressRing(
                          request: lead,
                          size: 34,
                          showPoster: true,
                        ),
                        const SizedBox(width: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                list.length > 1
                                    ? '${requestTitle(lead)} +${list.length - 1}'
                                    : requestTitle(lead),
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
                                  _slotLine(lead),
                                  key: ValueKey(_slotLine(lead)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: lead.stage == RequestStage.ready
                                        ? _kOkText
                                        : Colors.white70,
                                    fontSize: 12,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ],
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
                  ),
                ),
        );
      },
    );
  }
}

String _slotLine(RequestProgress r) {
  if (r.stage == RequestStage.ready) return 'Pronto · Assistir';
  final step = requestStepOf(r);
  final pct = r.fraction == null ? '' : ' · ${(r.fraction! * 100).round()}%';
  final base = requestStageShort(r.stage);
  return step == null ? r.text : '$base · $step$pct';
}

bool get hasVisibleRequests => requestProgress.visibleInCapsule.isNotEmpty;

/// Glass that hangs from the capsule.
class _HangingGlass extends StatelessWidget {
  final Widget child;
  final double width;

  const _HangingGlass({required this.child, required this.width});

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(18));
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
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
            enabled: !HomeBench.off('island'),
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xD61C1C20),
                borderRadius: radius,
                border: Border.all(color: Colors.white.withValues(alpha: .14)),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _IslandAlert extends StatefulWidget {
  final RequestProgress request;
  final String headline;
  final String body;
  final bool ready;
  final VoidCallback onClose;

  const _IslandAlert({
    required this.request,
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
            child: _HangingGlass(
              width: 340,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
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
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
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
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Timeline, hanging from the capsule (or centered when it is not on screen).

void showRequestTimeline(BuildContext context, {int? tmdbId}) {
  _closeAlert();
  final linked = requestIslandLink.leader != null;
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fechar',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, _, _) {
      final sheet = _HangingGlass(
        width: 400,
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
        scale: Tween(begin: .96, end: 1.0).animate(
          CurvedAnimation(parent: a, curve: Curves.easeOutCubic),
        ),
        alignment: Alignment.topRight,
        child: child,
      ),
    ),
  );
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
                  _TimelineEntry(request: list[i]),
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
    final current = RequestStage.steps.indexOf(r.stage);
    final color = requestStageColor(r.stage);
    const names = ['Pedido', 'Busca', 'Preparo', 'Biblioteca'];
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
                    r.text,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ready || offPath ? color : Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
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
                        ? _hhmm(r.times[RequestStage.steps[i]])
                        : i == current
                        ? 'agora'
                        : '',
                    fill: ready || i < current
                        ? 1
                        : i == current
                        ? (r.fraction ?? .5)
                        : 0,
                    current: !ready && i == current,
                    color: color,
                  ),
                ),
              ],
            ],
          ),
        if (r.detail != null) ...[
          const SizedBox(height: 12),
          Text(
            r.detail!,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
        if (ready) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              _Pill(
                label: 'Assistir',
                icon: Icons.play_arrow_rounded,
                solid: true,
                onTap: () {
                  Navigator.of(context).maybePop();
                  openRequest(r);
                },
              ),
              const SizedBox(width: 10),
              Text(
                r.hasPortugueseSubtitle
                    ? 'Pronto às ${_hhmm(r.times[RequestStage.ready])}'
                    : 'Legenda em português chegando',
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
        ],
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

  const _StepCell({
    required this.name,
    required this.time,
    required this.fill,
    required this.current,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final on = fill > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: TweenAnimationBuilder<double>(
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
        Text(
          time,
          style: const TextStyle(fontSize: 11, color: Colors.white54),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Home.

/// "A caminho" on Home: one poster per request still on its way, or just
/// finished, drawn with the same card the other rows use. Takes no room when
/// there is nothing to show.
class RequestsOnTheWayRow extends StatelessWidget {
  final double posterHeight;
  final double labelInset;
  final double headerTop;

  const RequestsOnTheWayRow({
    super.key,
    this.posterHeight = 150,
    this.labelInset = 16,
    this.headerTop = 16,
  });

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        final list = s.visible;
        final width = posterHeight * 2 / 3;
        final theme = Theme.of(context).textTheme;
        return AnimatedSize(
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: list.isEmpty
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        labelInset,
                        headerTop,
                        8,
                        8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'A caminho',
                            style: theme.titleMedium?.copyWith(
                              color: AppColorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Seus pedidos',
                            style: theme.bodySmall?.copyWith(
                              color: AppColorScheme.onSurface.withValues(
                                alpha: .95,
                              ),
                              fontWeight: FontWeight.w600,
                              shadows: const [
                                Shadow(blurRadius: 4, color: Colors.black54),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      padding: EdgeInsets.fromLTRB(labelInset, 6, labelInset, 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final r in list)
                            Padding(
                              padding: const EdgeInsets.only(right: 14),
                              child: _RequestPoster(request: r, width: width),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _RequestPoster extends StatelessWidget {
  final RequestProgress request;
  final double width;

  const _RequestPoster({required this.request, required this.width});

  @override
  Widget build(BuildContext context) {
    final r = request;
    final ready = r.stage == RequestStage.ready;
    final color = requestStageColor(r.stage);
    final step = requestStepOf(r);
    final ringSize = (width * .42).clamp(30.0, 56.0);
    return MediaCard(
      title: requestTitle(r),
      subtitle: ready ? 'Pronto para assistir' : r.text,
      imageUrl: requestPosterUrl(r),
      width: width,
      classicHomeLabel: true,
      cardFocusExpansion: false,
      overlayOccupiesTopLeft: true,
      onTap: () => ready ? openRequest(r) : showRequestTimeline(context, tmdbId: r.tmdbId),
      imageOverlays: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: .05),
                    Colors.black.withValues(alpha: ready ? .25 : .55),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 6,
          top: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              ready ? 'PRONTO' : (step?.replaceAll(' de ', '/') ?? requestStageShort(r.stage).toUpperCase()),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: .3,
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: RequestProgressRing(request: r, size: ringSize),
            ),
          ),
        ),
        Positioned(
          left: 6,
          right: 6,
          bottom: 6,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: r.overall),
              duration: const Duration(milliseconds: 600),
              builder: (context, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 4,
                backgroundColor: Colors.white.withValues(alpha: .28),
                color: color,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// A title's own page.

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
        final color = requestStageColor(r.stage);
        final step = requestStepOf(r);
        final label = r.stage == RequestStage.ready
            ? 'Pronto para assistir'
            : step == null
            ? requestStageShort(r.stage)
            : '${requestStageShort(r.stage)} · $step';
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
                  builder: (context, v, _) => CustomPaint(
                    painter: _RingPainter(v, Colors.white, 2.4),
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
        : '${r.stage.wire}${r.fraction}${_artFor(r)?.title}';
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
    Future<void>.delayed(
      const Duration(seconds: 3),
      requestProgress.refresh,
    ),
  );
}
