import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/models/media_bar_slide_item.dart';
import '../../../l10n/app_localizations.dart';

/// Home F: the words of a hero slide, set straight on the picture with no
/// panel behind them. A kick line, the logo or the title, the status and one
/// line of facts, two lines of the story, two buttons with a few small dots
/// beside them.
class FHeroInfo extends StatelessWidget {
  final MediaBarSlideItem item;
  final Widget title;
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
    required this.arrived,
    required this.focused,
    required this.dots,
    required this.activeDot,
    this.progress,
    this.onDot,
    required this.onPlay,
    required this.onMoreInfo,
  });

  static const _ink = Color(0xFFF4F5F7);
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
    final facts = <String>[
      if (item.year != null) '${item.year}',
      if (item.itemType != 'Series') runtimeLabel(item.runtime),
      item.genres.take(2).join(' · '),
    ].where((f) => f.isNotEmpty).toList();
    final rating = (item.communityRating ?? 0) > 0
        ? item.communityRating!.toStringAsFixed(1)
        : null;
    final playable = !item.isExternal;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              arrived ? l10n.homeHeroArrived : l10n.homeHeroFeatured,
              style: TextStyle(
                color: arrived ? _ok : _ink,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (arrived) ...[
              const SizedBox(width: 12),
              Text(
                l10n.homeHeroArrivedFrom,
                style: const TextStyle(color: _mute, fontSize: 20),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        title,
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playable) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _ok.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  l10n.seerrAvailableStatus,
                  style: const TextStyle(
                    color: _ok,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 18),
            ],
            for (final fact in facts) ...[
              Text(fact, style: const TextStyle(color: _body, fontSize: 21)),
              const SizedBox(width: 18),
            ],
            if (rating != null)
              Text(
                '★ $rating',
                style: const TextStyle(color: Color(0xFFF5C84C), fontSize: 21),
              ),
          ],
        ),
        if ((item.overview ?? '').isNotEmpty) ...[
          const SizedBox(height: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Text(
              item.overview!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _body, fontSize: 22, height: 1.42),
            ),
          ),
        ],
        const SizedBox(height: 24),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playable) ...[
              _FHeroButton(
                icon: Icons.play_arrow_rounded,
                label: l10n.watch,
                primary: true,
                ring: focused,
                onTap: onPlay,
              ),
              const SizedBox(width: 14),
            ],
            _FHeroButton(
              icon: Icons.info_outline_rounded,
              label: l10n.homeHeroMoreInfo,
              primary: !playable,
              ring: focused && !playable,
              onTap: onMoreInfo,
            ),
            // The dots ride on the buttons' line, so the hero ends at the
            // buttons.
            if (dots > 1) ...[
              const SizedBox(width: 22),
              FHeroDots(
                count: dots,
                active: activeDot,
                progress: progress,
                onTap: onDot,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _FHeroButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool ring;
  final VoidCallback onTap;

  const _FHeroButton({
    required this.icon,
    required this.label,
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
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 28),
          decoration: BoxDecoration(
            color: lit ? Colors.white : const Color(0xFF232730),
            borderRadius: BorderRadius.circular(29),
            border: Border.all(
              color: lit ? Colors.white : Colors.white24,
              width: 2,
            ),
            boxShadow: widget.ring
                ? const [BoxShadow(color: Color(0xFF4F8CFF), spreadRadius: 4)]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 26,
                color: lit ? const Color(0xFF111111) : Colors.white,
              ),
              const SizedBox(width: 10),
              Text(
                widget.label,
                style: TextStyle(
                  color: lit ? const Color(0xFF111111) : Colors.white,
                  fontSize: 21,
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

/// Fork (Home F): one dot per hero title. The current one is a short bar
/// that fills while its title is on screen; when it is full the hero moves on
/// and the next dot becomes the bar.
class FHeroDots extends StatefulWidget {
  final int count;
  final int active;
  final double? Function()? progress;
  final ValueChanged<int>? onTap;

  const FHeroDots({
    super.key,
    required this.count,
    required this.active,
    this.progress,
    this.onTap,
  });

  static const double dot = 10;
  static const double bar = 40;
  static const double gap = 10;

  @override
  State<FHeroDots> createState() => _FHeroDotsState();
}

class _FHeroDotsState extends State<FHeroDots> {
  /// How often the active dot's fill moves while the slide runs. The bar is
  /// 40 points wide and a slide lasts about ten seconds, so each step is under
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
              padding: EdgeInsets.only(
                right: i == widget.count - 1 ? 0 : FHeroDots.gap,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                width: i == widget.active ? FHeroDots.bar : FHeroDots.dot,
                height: FHeroDots.dot,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: i == widget.active
                      ? Colors.white.withValues(alpha: 0.32)
                      : Colors.white54,
                  borderRadius: BorderRadius.circular(FHeroDots.dot / 2),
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
