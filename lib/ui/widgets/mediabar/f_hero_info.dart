import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/models/media_bar_slide_item.dart';
import '../../../l10n/app_localizations.dart';
import '../offline_aware_image.dart';

/// Every size of the hero's words, already scaled to the window. The base
/// numbers are for reading at a desk in a 1512 x 954 window. They used to be
/// the TV's, which filled over half of a laptop window.
class FHeroMetrics {
  /// How much larger or smaller than the base window everything draws.
  final double scale;

  const FHeroMetrics(this.scale);

  static const _baseWindow = Size(1512, 954);

  /// Follows the tighter side of the window. The floor keeps the story
  /// readable in a small window, the ceiling keeps a large display calm.
  factory FHeroMetrics.forWindow(Size window) => FHeroMetrics(
    math
        .min(
          window.width / _baseWindow.width,
          window.height / _baseWindow.height,
        )
        .clamp(0.9, 1.35),
  );

  double get kick => 11.5 * scale;
  double get kickGap => 12 * scale;
  double get logoWidth => 380 * scale;

  /// Taller than a wide logo ever needs, so a square one isn't tiny.
  double get logoMaxHeight => 124 * scale;
  double get factsGap => 14 * scale;
  double get facts => 13.5 * scale;
  double get storyGap => 10 * scale;
  double get story => 14.5 * scale;
  double get storyWidth => 470 * scale;
  double get buttonsGap => 20 * scale;
  double get buttonHeight => 38 * scale;
  double get buttonPadding => 18 * scale;
  double get buttonText => 14 * scale;
  double get buttonIcon => 18 * scale;
  double get buttonGap => 10 * scale;
  double get dot => 7 * scale;
}

/// What the keyboard can rest on in the hero, left to right.
enum FHeroStop { play, info, dots }

/// Home F: the words of a hero slide, set straight on the picture with no
/// panel behind them. A small kick line, the logo or the title, one quiet line
/// with the status and the facts, three lines of the story, two buttons with a
/// few small dots beside them.
class FHeroInfo extends StatelessWidget {
  final MediaBarSlideItem item;
  final Widget title;
  final FHeroMetrics metrics;
  final bool arrived;

  /// Where the keyboard is, or null while the hero has no focus.
  final FHeroStop? stop;

  /// The name of every title in the run, in order.
  final List<String> titles;
  final int activeDot;

  /// Whether the run is standing still because the person took over (or never
  /// moves on by itself): the ring stays whole instead of counting.
  final bool held;

  /// How far the active slide is through its turn (0 to 1), or null while
  /// the hero is not moving on by itself.
  final double? Function()? progress;
  final ValueChanged<int>? onDot;
  final VoidCallback onPlay;
  final VoidCallback onMoreInfo;

  const FHeroInfo({
    super.key,
    required this.item,
    required this.title,
    required this.metrics,
    required this.arrived,
    required this.stop,
    required this.titles,
    required this.activeDot,
    this.held = false,
    this.progress,
    this.onDot,
    required this.onPlay,
    required this.onMoreInfo,
  });

  static const _kick = Color(0xFFC9CDD6);
  static const _mute = Color(0xFFA7ADB9);
  static const _ok = Color(0xFF3ECF8E);
  static const _body = Color(0xFFD6D9DF);

  static String runtimeLabel(Duration? runtime) {
    if (runtime == null || runtime.inMinutes <= 0) return '';
    final h = runtime.inHours;
    final m = runtime.inMinutes % 60;
    if (h == 0) return '${m}m';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final m = metrics;
    final playable = !item.isExternal;
    // Titles differ in height, so both sit on the line the buttons share
    // while they cross. The buttons and the dots stay put meanwhile.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomLeft,
            children: [...previous, ?current],
          ),
          child: KeyedSubtree(
            key: ValueKey('f_${item.itemId}'),
            child: _words(l10n, m, playable),
          ),
        ),
        SizedBox(height: m.buttonsGap),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playable) ...[
              _FHeroButton(
                icon: Icons.play_arrow_rounded,
                label: l10n.watch,
                metrics: m,
                primary: true,
                ring: stop == FHeroStop.play,
                onTap: onPlay,
              ),
              SizedBox(width: m.buttonGap),
            ],
            _FHeroButton(
              icon: Icons.info_outline_rounded,
              label: l10n.homeHeroMoreInfo,
              metrics: m,
              primary: !playable,
              ring: stop == FHeroStop.info,
              onTap: onMoreInfo,
            ),
            // The dots ride on the buttons' line, so the hero ends at the
            // buttons.
            if (titles.length > 1) ...[
              SizedBox(width: m.buttonGap),
              FHeroSelector(
                titles: titles,
                active: activeDot,
                selected: stop == FHeroStop.dots,
                held: held,
                progress: progress,
                onSelect: onDot,
                metrics: m,
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _words(AppLocalizations l10n, FHeroMetrics m, bool playable) {
    final rating = (item.communityRating ?? 0) > 0
        ? item.communityRating!.toStringAsFixed(1)
        : null;
    final facts = <InlineSpan>[
      if (playable)
        TextSpan(
          text: '● ${l10n.seerrAvailableStatus}',
          style: const TextStyle(color: _ok, fontWeight: FontWeight.w600),
        ),
      for (final fact in [
        if (item.year != null) '${item.year}',
        if (item.itemType != 'Series') runtimeLabel(item.runtime),
        item.genres.take(2).join(', '),
      ])
        if (fact.isNotEmpty) TextSpan(text: fact),
      if (rating != null)
        TextSpan(
          text: '★ $rating',
          style: const TextStyle(color: Color(0xFFF5C84C)),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (arrived ? l10n.homeHeroArrived : l10n.homeHeroFeatured)
                  .toUpperCase(),
              style: TextStyle(
                color: arrived ? _ok : _kick,
                fontSize: m.kick,
                fontWeight: FontWeight.w600,
                letterSpacing: m.kick * 0.16,
              ),
            ),
            if (arrived) ...[
              SizedBox(width: m.buttonGap),
              Text(
                l10n.homeHeroArrivedFrom,
                style: TextStyle(color: _mute, fontSize: m.facts),
              ),
            ],
          ],
        ),
        SizedBox(height: m.kickGap),
        title,
        if (facts.isNotEmpty) ...[
          SizedBox(height: m.factsGap),
          Text.rich(
            TextSpan(
              children: [
                for (final (i, fact) in facts.indexed) ...[
                  if (i > 0) const TextSpan(text: '  ·  '),
                  fact,
                ],
              ],
            ),
            maxLines: 1,
            style: TextStyle(color: _mute, fontSize: m.facts),
          ),
        ],
        if ((item.overview ?? '').isNotEmpty) ...[
          SizedBox(height: m.storyGap),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: m.storyWidth),
            child: Text(
              item.overview!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _body, fontSize: m.story, height: 1.45),
            ),
          ),
        ],
      ],
    );
  }
}

/// The title's logo, as tall as it really is at the hero's width, so a wide
/// logo leaves no hole between the kick line and the facts.
class FHeroLogo extends StatelessWidget {
  final String? url;
  final FHeroMetrics metrics;

  /// The written title, for a title without a logo or one that fails to load.
  final Widget fallback;

  const FHeroLogo({
    super.key,
    required this.url,
    required this.metrics,
    required this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    final width = metrics.logoWidth;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: width,
        maxHeight: metrics.logoMaxHeight,
      ),
      child: url == null
          ? fallback
          : OfflineAwareImage(
              imageUrl: url,
              priority: ImageFetchPriority.high,
              errorWidget: (_, _, _) => fallback,
              imageBuilder: (context, provider) {
                Widget logo() => Image(
                  image: provider,
                  width: width,
                  fit: BoxFit.contain,
                  alignment: Alignment.centerLeft,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                );
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      top: 2,
                      bottom: -2,
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                        child: ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            AppColorScheme.scrim.withValues(alpha: 0.4),
                            BlendMode.srcATop,
                          ),
                          child: logo(),
                        ),
                      ),
                    ),
                    logo(),
                  ],
                );
              },
            ),
    );
  }
}

class _FHeroButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final FHeroMetrics metrics;
  final bool primary;
  final bool ring;
  final VoidCallback onTap;

  const _FHeroButton({
    required this.icon,
    required this.label,
    required this.metrics,
    required this.primary,
    required this.ring,
    required this.onTap,
  });

  @override
  State<_FHeroButton> createState() => _FHeroButtonState();
}

class _FHeroButtonState extends State<_FHeroButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final lit = widget.primary || _hover;
    final m = widget.metrics;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: m.buttonHeight,
          padding: EdgeInsets.symmetric(horizontal: m.buttonPadding),
          decoration: BoxDecoration(
            color: lit ? Colors.white : const Color(0xFF232730),
            borderRadius: BorderRadius.circular(m.buttonHeight / 2),
            border: Border.all(
              color: lit ? Colors.white : Colors.white24,
              width: 1.5,
            ),
            boxShadow: widget.ring
                ? const [BoxShadow(color: Color(0xFF4F8CFF), spreadRadius: 3)]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: m.buttonIcon,
                color: lit ? const Color(0xFF111111) : Colors.white,
              ),
              SizedBox(width: m.buttonText * 0.45),
              Text(
                widget.label,
                style: TextStyle(
                  color: lit ? const Color(0xFF111111) : Colors.white,
                  fontSize: m.buttonText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The run of hero titles as one control: arrows that show up under the mouse
/// or the keyboard, the dots between them, and the place in the run while the
/// keyboard is on it.
class FHeroSelector extends StatefulWidget {
  final List<String> titles;
  final int active;
  final bool selected;
  final bool held;
  final double? Function()? progress;
  final ValueChanged<int>? onSelect;
  final FHeroMetrics metrics;

  const FHeroSelector({
    super.key,
    required this.titles,
    required this.active,
    required this.selected,
    required this.held,
    required this.metrics,
    this.progress,
    this.onSelect,
  });

  @override
  State<FHeroSelector> createState() => _FHeroSelectorState();
}

class _FHeroSelectorState extends State<FHeroSelector> {
  bool _hover = false;

  Widget _arrow(IconData icon, int target) {
    final m = widget.metrics;
    final enabled = target >= 0 && target < widget.titles.length;
    final shown = _hover || widget.selected;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => widget.onSelect?.call(target) : null,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: !shown
              ? 0
              : enabled
              ? 0.9
              : 0.25,
          child: SizedBox(
            width: m.dot * 2.6,
            height: double.infinity,
            child: Icon(icon, size: m.dot * 2.6, color: Colors.white),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics;
    final count = widget.titles.length;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: m.buttonHeight,
            padding: EdgeInsets.symmetric(horizontal: m.dot * 0.6),
            decoration: BoxDecoration(
              color: widget.selected
                  ? const Color(0xFF232730)
                  : const Color(0x00232730),
              borderRadius: BorderRadius.circular(m.buttonHeight / 2),
              boxShadow: [
                if (widget.selected)
                  const BoxShadow(color: Color(0xFF4F8CFF), spreadRadius: 3),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _arrow(Icons.chevron_left_rounded, widget.active - 1),
                FHeroDots(
                  count: count,
                  active: widget.active,
                  held: widget.held,
                  progress: widget.progress,
                  onTap: widget.onSelect,
                  labels: widget.titles,
                  dot: m.dot,
                ),
                _arrow(Icons.chevron_right_rounded, widget.active + 1),
              ],
            ),
          ),
        ),
        SizedBox(width: m.buttonGap),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: widget.selected ? 1 : 0,
          child: Text(
            AppLocalizations.of(context)
                .homeHeroPosition(widget.active + 1, count),
            style: TextStyle(color: FHeroInfo._mute, fontSize: m.facts),
          ),
        ),
      ],
    );
  }
}

/// Fork (Home F): one dot per hero title, none of which ever moves. A ring
/// sits around the current one and closes as its turn runs. When the hero
/// moves on, the whole ring glides to the next dot, opens again and starts
/// over.
class FHeroDots extends StatefulWidget {
  final int count;
  final int active;

  /// Keeps the ring whole instead of counting.
  final bool held;
  final double? Function()? progress;
  final ValueChanged<int>? onTap;

  /// Shown over a dot under the mouse.
  final List<String> labels;
  final double dot;

  const FHeroDots({
    super.key,
    required this.count,
    required this.active,
    this.held = false,
    this.progress,
    this.onTap,
    this.labels = const [],
    this.dot = 7,
  });

  @override
  State<FHeroDots> createState() => FHeroDotsState();
}

class FHeroDotsState extends State<FHeroDots> with TickerProviderStateMixin {
  /// How often the ring's fill moves while the slide runs. The ring is some
  /// 48 points around and a slide lasts about ten seconds, so each step is
  /// about half a physical pixel at this rate and the fill looks continuous.
  /// Driving it from a vsync ticker instead asked for a new frame on every
  /// refresh (120 a second on a ProMotion Mac), which kept the whole Home
  /// repainting forever while it sat still. Only the short glide between two
  /// dots uses one.
  static const _fillStep = Duration(milliseconds: 60);

  /// While the slide holds still (mouse over the hero, a trailer, the window
  /// paused) the ring is only checked this often, which schedules no frames.
  static const _holdCheck = Duration(milliseconds: 500);

  static const _glide = Duration(milliseconds: 460);

  Timer? _timer;
  bool _stepping = false;
  final _fill = ValueNotifier<double>(0);

  late final _move = AnimationController(
    vsync: this,
    duration: _glide,
    value: 1,
  )..addStatusListener(_onMoveStatus);

  /// 1 while the ring is whole whatever the count says: on the move or held.
  late final _whole = AnimationController(
    vsync: this,
    value: widget.held ? 1 : 0,
  );
  late bool _wantWhole = widget.held;
  late double _from = widget.active.toDouble();
  late double _to = _from;

  double get _position =>
      _from + (_to - _from) * Curves.easeInOutCubic.transform(_move.value);

  /// How much of the ring is drawn, 0 to 1.
  @visibleForTesting
  double get ring => math.max(_fill.value, _whole.value);

  /// Where the ring is, in dots.
  @visibleForTesting
  double get position => _position;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(FHeroDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _from = _position;
      _to = widget.active.toDouble();
      _move.forward(from: 0);
      _settle();
      _fill.value = 0;
    } else {
      _settle();
    }
    _sync();
  }

  void _onMoveStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _settle();
  }

  /// Closes the ring while it travels or holds, and lets it open again after,
  /// always from what is on screen, so it never jumps.
  void _settle() {
    final whole = widget.held || _move.isAnimating;
    if (whole == _wantWhole) return;
    _wantWhole = whole;
    if (whole) {
      _whole.value = ring;
      _whole.animateTo(
        1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    } else {
      _whole.animateBack(
        0,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeInOut,
      );
    }
  }

  /// Picks the right pace for the current state: steps while the slide runs,
  /// a slow check while it holds, nothing when there is no progress at all.
  ///
  /// A rebuild in the same state keeps the running timer, so a parent that
  /// rebuilds often never starves the fill.
  void _sync() {
    final progress = widget.progress;
    if (progress == null) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    final value = progress();
    final stepping = value != null;
    // Starting or after a slide change, show where the slide already is
    // instead of waiting for the first step.
    if (value != null && (_timer == null || _fill.value == 0)) {
      _fill.value = value;
    }
    if (widget.held) _fill.value = 0;
    if (_timer != null && stepping == _stepping) return;
    _timer?.cancel();
    _stepping = stepping;
    _timer = Timer.periodic(stepping ? _fillStep : _holdCheck, _onTick);
  }

  void _onTick(Timer _) {
    if (!mounted) return;
    final value = widget.progress?.call();
    // Null means the hero is holding still: the ring keeps what it had.
    if ((value != null) != _stepping) {
      _sync();
      if (value == null) return;
    }
    if (value == null || (value - _fill.value).abs() < 0.002) return;
    _fill.value = value;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _move.dispose();
    _whole.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pitch = widget.dot * 2.7;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _FHeroDotsPainter(this, widget.count, widget.dot),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.count; i++)
              _zone(
                i,
                MouseRegion(
                  cursor: widget.onTap == null
                      ? MouseCursor.defer
                      : SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: widget.onTap == null ? null : () => widget.onTap!(i),
                    behavior: HitTestBehavior.opaque,
                    // The dots are small, so the room around each takes the
                    // click.
                    child: SizedBox(width: pitch, height: widget.dot * 4.4),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _zone(int i, Widget child) {
    if (i >= widget.labels.length) return child;
    return Tooltip(
      message: widget.labels[i],
      preferBelow: false,
      waitDuration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: const Color(0xFF232730),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      child: child,
    );
  }
}

class _FHeroDotsPainter extends CustomPainter {
  final FHeroDotsState state;
  final int count;
  final double dot;

  _FHeroDotsPainter(this.state, this.count, this.dot)
    : super(
        repaint: Listenable.merge([state._move, state._whole, state._fill]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final pitch = size.width / count;
    final y = size.height / 2;
    final at = state._position;
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final near = (1 - (i - at).abs()).clamp(0.0, 1.0);
      paint.color = Colors.white.withValues(alpha: 0.5 + 0.5 * near);
      canvas.drawCircle(
        Offset((i + 0.5) * pitch, y),
        dot * (0.42 + 0.12 * near),
        paint,
      );
    }
    final circle = Rect.fromCircle(
      center: Offset((at + 0.5) * pitch, y),
      radius: dot * 1.08,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = dot * 0.24
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.25);
    canvas.drawOval(circle, stroke);
    final ring = state.ring;
    if (ring < 0.004) return;
    stroke.color = Colors.white;
    canvas.drawArc(circle, -math.pi / 2, ring * 2 * math.pi, false, stroke);
  }

  @override
  bool shouldRepaint(_FHeroDotsPainter old) =>
      old.count != count || old.dot != dot || old.state != state;
}
