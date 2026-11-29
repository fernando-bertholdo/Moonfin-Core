// Fork only. The "island" that follows requests through the homelab: a pill
// by the clock, a row on Home and a panel in place of the request button on
// a title's page, plus a floating alert at every step.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../data/services/pedidos/request_progress.dart';
import '../../navigation/app_router.dart';
import '../../navigation/destinations.dart';
import '../floating_notification.dart';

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

const _kOk = Color(0xFF2FBF71);
const _kOkText = Color(0xFF8FF0B8);
const _kWait = Color(0xFFFFD77A);
const _kBlue = Color(0xFF4C8DFF);
const _kGlass = Color(0xCC161921);

const _stepNames = ['Pedido', 'Busca', 'Preparo', 'Biblioteca'];

void openRequest(RequestProgress r) {
  appRouter.push(
    Destinations.seerrMedia(
      '${r.tmdbId}',
      mediaType: r.isTv ? 'tv' : 'movie',
      title: r.title.isEmpty ? null : r.title,
    ),
  );
}

void _alert(RequestProgressEvent e) {
  final context = appRouter.routerDelegate.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final r = e.request;
  if (e.subtitleArrived) {
    FloatingNotification.show(
      context,
      'Legenda em português pronta',
      r.displayTitle,
      () => openRequest(r),
      icon: Icons.subtitles_outlined,
      duration: const Duration(seconds: 4),
    );
    return;
  }
  if (e.becameReady) {
    FloatingNotification.show(
      context,
      '${r.displayTitle} está pronto',
      'Já dá para assistir no Moonfin.',
      () => openRequest(r),
      icon: Icons.check_circle_outline,
      duration: const Duration(seconds: 20),
      actions: [('Assistir agora', () => openRequest(r))],
    );
    return;
  }
  FloatingNotification.show(
    context,
    r.text.isEmpty ? 'Pedido atualizado' : r.text,
    '${r.displayTitle}${r.detail == null ? '' : ' · ${r.detail}'}',
    () => openRequest(r),
    icon: switch (r.stage) {
      RequestStage.needsAttention => Icons.error_outline,
      RequestStage.comingSoon => Icons.event_outlined,
      _ => Icons.downloading_outlined,
    },
    duration: const Duration(seconds: 4),
  );
}

/// A ring that fills as the request moves, with a check when it is ready.
class RequestProgressRing extends StatelessWidget {
  final RequestProgress request;
  final double size;

  const RequestProgressRing({super.key, required this.request, this.size = 26});

  @override
  Widget build(BuildContext context) {
    final ready = request.stage == RequestStage.ready;
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: request.overall),
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _RingPainter(
            value,
            ready ? _kOk : _kBlue,
            attention: request.stage == RequestStage.needsAttention,
          ),
          child: ready
              ? Icon(Icons.check, size: size * .55, color: _kOkText)
              : null,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final Color color;
  final bool attention;

  _RingPainter(this.value, this.color, {this.attention = false});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .14;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = Colors.white.withValues(alpha: .18),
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
        ..color = attention ? _kWait : color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.color != color || old.attention != attention;
}

/// The four step bar with names under each step.
class RequestStepsBar extends StatelessWidget {
  final RequestProgress request;

  const RequestStepsBar({super.key, required this.request});

  @override
  Widget build(BuildContext context) {
    final ready = request.stage == RequestStage.ready;
    final current = RequestStage.steps.indexOf(request.stage);
    return Row(
      children: [
        for (var i = 0; i < _stepNames.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(
                      end: ready || i < current
                          ? 1
                          : i == current
                          ? (request.fraction ?? .45)
                          : 0,
                    ),
                    duration: const Duration(milliseconds: 600),
                    builder: (context, v, _) => LinearProgressIndicator(
                      value: v,
                      minHeight: 5,
                      backgroundColor: Colors.white.withValues(alpha: .14),
                      color: ready ? _kOk : _kBlue,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _stepNames[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: i == current ? Colors.white : Colors.white60,
                    fontWeight: i == current
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Glass extends StatelessWidget {
  final Widget child;
  final BorderRadius radius;
  final EdgeInsets padding;
  final bool ready;

  const _Glass({
    required this.child,
    required this.radius,
    this.padding = EdgeInsets.zero,
    this.ready = false,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          padding: padding,
          decoration: BoxDecoration(
            color: _kGlass,
            borderRadius: radius,
            border: Border.all(
              color: ready
                  ? _kOk.withValues(alpha: .75)
                  : Colors.white.withValues(alpha: .10),
              width: ready ? 1.6 : 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

Widget _subtitleChip(RequestProgress r) {
  final ok = r.hasPortugueseSubtitle;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: (ok ? _kOk : const Color(0xFFF0B429)).withValues(alpha: .2),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      ok ? '✓ Legenda PT-BR' : 'Legenda PT-BR chegando',
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: ok ? _kOkText : _kWait,
      ),
    ),
  );
}

/// Rebuilds [builder] whenever the requests change, and starts polling.
class _Listen extends StatefulWidget {
  final Widget Function(BuildContext, RequestProgressService) builder;

  const _Listen({required this.builder});

  @override
  State<_Listen> createState() => _ListenState();
}

class _ListenState extends State<_Listen> {
  @override
  void initState() {
    super.initState();
    requestProgress.ensureStarted();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: requestProgress,
    builder: (context, _) => widget.builder(context, requestProgress),
  );
}

/// The pill beside the clock. Nothing at all when no request is on its way.
class RequestIsland extends StatelessWidget {
  const RequestIsland({super.key});

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        final list = s.visible;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          switchInCurve: Curves.easeOutBack,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: a, child: child),
          ),
          child: list.isEmpty
              ? const SizedBox.shrink(key: ValueKey('none'))
              : _IslandPill(
                  key: const ValueKey('pill'),
                  lead: list.first,
                  others: list.length - 1,
                ),
        );
      },
    );
  }
}

class _IslandPill extends StatelessWidget {
  final RequestProgress lead;
  final int others;

  const _IslandPill({super.key, required this.lead, required this.others});

  @override
  Widget build(BuildContext context) {
    final ready = lead.stage == RequestStage.ready;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => _showTimeline(context),
        child: _Glass(
          radius: BorderRadius.circular(22),
          ready: ready,
          padding: const EdgeInsets.fromLTRB(8, 6, 14, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                RequestProgressRing(request: lead),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        others > 0
                            ? '${lead.displayTitle} +$others'
                            : lead.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: Text(
                          _pillLine(lead),
                          key: ValueKey(_pillLine(lead)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showTimeline(BuildContext context) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Fechar',
      barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => const _TimelineSheet(),
      transitionBuilder: (context, a, _, child) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -.03),
            end: Offset.zero,
          ).animate(a),
          child: child,
        ),
      ),
    );
  }
}

String _pillLine(RequestProgress r) {
  final pct = r.fraction == null ? '' : ' · ${(r.fraction! * 100).round()}%';
  return '${r.text}$pct';
}

String _hhmm(DateTime? t) => t == null
    ? ''
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _TimelineSheet extends StatelessWidget {
  const _TimelineSheet();

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 64;
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: EdgeInsets.only(top: top, right: 24),
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(
            width: 380,
            child: _Glass(
              radius: BorderRadius.circular(16),
              padding: const EdgeInsets.all(16),
              child: _Listen(
                builder: (context, s) {
                  final list = s.visible;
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimelineEntry extends StatelessWidget {
  final RequestProgress request;

  const _TimelineEntry({required this.request});

  @override
  Widget build(BuildContext context) {
    final r = request;
    final ready = r.stage == RequestStage.ready;
    final current = RequestStage.steps.indexOf(r.stage);
    const names = [
      'Pedido recebido',
      'Procurando a melhor versão',
      'Preparando o arquivo',
      'Chegando na biblioteca',
    ];
    Widget line(String name, RequestStage st, int i, {bool last = false}) {
      final done = ready || (current >= 0 && i < current);
      final cur = !ready && i == current;
      final color = last && ready ? _kOk : _kBlue;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 12,
              height: 12,
              margin: const EdgeInsets.only(top: 3, right: 10),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done || (last && ready) ? color : Colors.transparent,
                border: Border.all(
                  color: done || cur || (last && ready)
                      ? color
                      : Colors.white30,
                  width: 2,
                ),
              ),
            ),
            Expanded(
              child: Text(
                name,
                style: TextStyle(
                  fontSize: 13,
                  color: done || cur || (last && ready)
                      ? Colors.white
                      : Colors.white54,
                  fontWeight: cur ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            Text(
              _hhmm(r.times[st]),
              style: const TextStyle(fontSize: 11.5, color: Colors.white54),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            RequestProgressRing(request: r, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.displayTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  if (r.detail != null)
                    Text(
                      r.detail!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (r.stage == RequestStage.needsAttention ||
            r.stage == RequestStage.comingSoon)
          Text(
            r.text,
            style: const TextStyle(color: _kWait, fontSize: 13),
          )
        else ...[
          for (var i = 0; i < names.length; i++)
            line(names[i], RequestStage.steps[i], i),
          line('Pronto para assistir', RequestStage.ready, 4, last: true),
        ],
        if (ready) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              _PlayButton(request: r, onPressed: () {
                Navigator.of(context).maybePop();
                openRequest(r);
              }),
              const SizedBox(width: 10),
              _subtitleChip(r),
            ],
          ),
        ],
      ],
    );
  }
}

class _PlayButton extends StatelessWidget {
  final RequestProgress request;
  final VoidCallback onPressed;

  const _PlayButton({required this.request, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: const Icon(Icons.play_arrow_rounded),
      label: const Text(
        'Assistir',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// The card a request shows on Home and on its own page.
class _RequestCard extends StatelessWidget {
  final RequestProgress request;
  final bool showTitle;

  const _RequestCard({required this.request, this.showTitle = true});

  @override
  Widget build(BuildContext context) {
    final r = request;
    final ready = r.stage == RequestStage.ready;
    return _Glass(
      radius: BorderRadius.circular(16),
      ready: ready,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              RequestProgressRing(request: r, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showTitle)
                      Text(
                        r.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: Text(
                        _pillLine(r),
                        key: ValueKey(_pillLine(r)),
                        style: TextStyle(
                          color: showTitle ? Colors.white70 : Colors.white,
                          fontSize: showTitle ? 12.5 : 15,
                          fontWeight: showTitle
                              ? FontWeight.w400
                              : FontWeight.w700,
                        ),
                      ),
                    ),
                    if (r.detail != null && !ready)
                      Text(
                        r.detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (ready)
            Row(
              children: [
                _PlayButton(request: r, onPressed: () => openRequest(r)),
                const SizedBox(width: 10),
                _subtitleChip(r),
              ],
            )
          else if (r.stage == RequestStage.needsAttention ||
              r.stage == RequestStage.comingSoon)
            const SizedBox.shrink()
          else
            RequestStepsBar(request: r),
        ],
      ),
    );
  }
}

/// "A caminho" on Home: one card per request still on its way, or just
/// finished. Takes no room when there is nothing to show.
class RequestsOnTheWayRow extends StatelessWidget {
  final double horizontalPadding;

  const RequestsOnTheWayRow({super.key, this.horizontalPadding = 32});

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        final list = s.visible;
        return AnimatedSize(
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: list.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    14,
                    horizontalPadding,
                    8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'A caminho',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final r in list)
                              Padding(
                                padding: const EdgeInsets.only(right: 14),
                                child: SizedBox(
                                  width: 420,
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () => openRequest(r),
                                      child: _RequestCard(request: r),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// On a title's own page, the progress takes the request button's place.
/// Shows [fallback] while the homelab knows nothing about this title, and
/// keeps asking every few seconds while the page is open, so a request sent
/// from here shows up quickly.
class RequestProgressDock extends StatefulWidget {
  final int tmdbId;
  final Widget? fallback;

  const RequestProgressDock({super.key, required this.tmdbId, this.fallback});

  @override
  State<RequestProgressDock> createState() => _RequestProgressDockState();
}

class _RequestProgressDockState extends State<RequestProgressDock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(requestProgress.refresh());
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      final r = requestProgress.forTmdb(widget.tmdbId);
      if (r == null || r.stage.isOpen) unawaited(requestProgress.refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _Listen(
      builder: (context, s) {
        final r = s.forTmdb(widget.tmdbId);
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          child: r == null || !r.stage.isOpen
              ? KeyedSubtree(
                  key: const ValueKey('fallback'),
                  child: widget.fallback ?? const SizedBox.shrink(),
                )
              : ConstrainedBox(
                  key: const ValueKey('dock'),
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: _RequestCard(request: r, showTitle: false),
                ),
        );
      },
    );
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
