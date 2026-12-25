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
  double get dot => 6 * scale;
  double get dotBar => 30 * scale;
  double get dotGap => 6 * scale;
}

/// Home F: the words of a hero slide, set straight on the picture with no
/// panel behind them. A small kick line, the logo or the title, one quiet line
/// with the status and the facts, three lines of the story, two buttons with a
/// few small dots beside them.
class FHeroInfo extends StatelessWidget {
  final MediaBarSlideItem item;
  final Widget title;
  final FHeroMetrics metrics;
  final bool arrived;
  final bool focused;
  final int dots;
  final int activeDot;

  /// How far the active slide is through its turn (0 to 1), or null while
  /// the hero is not moving on by itself. Read every frame.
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
    required this.focused,
    required this.dots,
    required this.activeDot,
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
    final rating = (item.communityRating ?? 0) > 0
        ? item.communityRating!.toStringAsFixed(1)
        : null;
    final playable = !item.isExternal;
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
                ring: focused,
                onTap: onPlay,
              ),
              SizedBox(width: m.buttonGap),
            ],
            _FHeroButton(
              icon: Icons.info_outline_rounded,
              label: l10n.homeHeroMoreInfo,
              metrics: m,
              primary: !playable,
              ring: focused && !playable,
              onTap: onMoreInfo,
            ),
            // The dots ride on the buttons' line, so the hero ends at the
            // buttons.
            if (dots > 1) ...[
              SizedBox(width: m.buttonPadding),
              FHeroDots(
                count: dots,
                active: activeDot,
                progress: progress,
                onTap: onDot,
                dot: m.dot,
                bar: m.dotBar,
                gap: m.dotGap,
              ),
            ],
          ],
        ),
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

/// Fork (Home F): one dot per hero title. The current one is a short bar
/// that fills while its title is on screen; when it is full the hero moves on
/// and the next dot becomes the bar.
class FHeroDots extends StatefulWidget {
  final int count;
  final int active;
  final double? Function()? progress;
  final ValueChanged<int>? onTap;
  final double dot;
  final double bar;
  final double gap;

  const FHeroDots({
    super.key,
    required this.count,
    required this.active,
    this.progress,
    this.onTap,
    this.dot = 6,
    this.bar = 30,
    this.gap = 6,
  });

  @override
  State<FHeroDots> createState() => _FHeroDotsState();
}

class _FHeroDotsState extends State<FHeroDots> {
  /// How often the active dot's fill moves while the slide runs. The bar is
  /// some 30 points wide and a slide lasts about ten seconds, so each step is under
  /// a physical pixel at this rate and the fill looks continuous. Driving it
  /// from a vsync ticker instead asked for a new frame on every refresh (120
  /// a second on a ProMotion Mac), which kept the whole Home repainting
  /// forever while it sat still.
  static const _fillStep = Duration(milliseconds: 80);

  /// While the slide holds still (mouse over the hero, a trailer, the window
  /// paused) the bar is only checked this often, which schedules no frames.
  static const _holdCheck = Duration(milliseconds: 500);

  Timer? _timer;
  bool _stepping = false;
  double _fill = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(FHeroDots old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _fill = 0;
    _sync();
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
    if (value != null && (_timer == null || _fill == 0)) _fill = value;
    if (_timer != null && stepping == _stepping) return;
    _timer?.cancel();
    _stepping = stepping;
    _timer = Timer.periodic(stepping ? _fillStep : _holdCheck, _onTick);
  }

  void _onTick(Timer _) {
    if (!mounted) return;
    final value = widget.progress?.call();
    // Null means the hero is holding still: the bar keeps what it had.
    if ((value != null) != _stepping) {
      _sync();
      if (value == null) return;
    }
    if (value == null || (value - _fill).abs() < 0.002) return;
    setState(() => _fill = value);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < widget.count; i++)
          GestureDetector(
            onTap: widget.onTap == null ? null : () => widget.onTap!(i),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              // The dots are small, so the room around each takes the click.
              padding: EdgeInsets.symmetric(
                horizontal: widget.gap / 2,
                vertical: 10,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                width: i == widget.active ? widget.bar : widget.dot,
                height: widget.dot,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: i == widget.active
                      ? Colors.white.withValues(alpha: 0.32)
                      : Colors.white54,
                  borderRadius: BorderRadius.circular(widget.dot / 2),
                ),
                child: i == widget.active
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: widget.progress == null ? 1 : _fill,
                          heightFactor: 1,
                          child: const DecoratedBox(
                            decoration: BoxDecoration(color: Colors.white),
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}
