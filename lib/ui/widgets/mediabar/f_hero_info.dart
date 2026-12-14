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
    required this.onPlay,
    required this.onMoreInfo,
  });

  static const _ink = Color(0xFFF4F5F7);
  static const _mute = Color(0xFFA7ADB9);
  static const _ok = Color(0xFF3ECF8E);
  static const _body = Color(0xFFD6D9DF);

  /// One dot per slide up to five, then each dot stands for a share of the run.
  static int activeDotFor(int index, int total, {int maxDots = 5}) =>
      total <= maxDots
      ? index
      : ((index / total) * maxDots).floor().clamp(0, maxDots - 1);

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
              for (var i = 0; i < dots; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.only(right: 10),
                  width: i == activeDot ? 34 : 12,
                  height: 10,
                  decoration: BoxDecoration(
                    color: i == activeDot ? Colors.white : Colors.white54,
                    borderRadius: BorderRadius.circular(5),
                  ),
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
