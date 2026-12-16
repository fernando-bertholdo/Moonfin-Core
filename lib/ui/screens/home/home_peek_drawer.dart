import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/bounded_network_image.dart';
import '../../../data/services/premios/premios_service.dart';
import '../../widgets/award_widgets.dart';
import 'home_row_card_image.dart';

/// Which way the details drawer was left, so the Home can put focus back on
/// the card or move it to the next row.
enum PeekDrawerExit { up, down, dismissed }

/// The "{time} left" line for an item with saved progress.
String? peekRemainingLine(AggregatedItem item, AppLocalizations l10n) {
  final total = item.runTimeTicks;
  final position = item.playbackPositionTicks;
  if (total == null || position == null || position <= 0 || total <= position) {
    return null;
  }
  final minutes = ((total - position) / 600000000).round();
  if (minutes <= 0) return null;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  final time = hours == 0 ? '${minutes}m' : (rest == 0 ? '${hours}h' : '${hours}h ${rest}m');
  return l10n.timeRemaining(time);
}

/// The details drawer that opens under a Home row: the title's still on the
/// right, its facts and overview on the left, and Play/Resume plus the full
/// page. Up or Escape returns to the card, Down moves to the next row.
class HomePeekDrawer extends StatefulWidget {
  const HomePeekDrawer({
    super.key,
    required this.item,
    required this.rowTitle,
    required this.imageUrl,
    required this.onPlay,
    required this.onOpen,
    required this.onExit,
    this.scale = 1.0,
  });

  final AggregatedItem item;
  final String rowTitle;
  final String? imageUrl;
  final VoidCallback onPlay;
  final VoidCallback onOpen;
  final ValueChanged<PeekDrawerExit> onExit;
  final double scale;

  @override
  State<HomePeekDrawer> createState() => _HomePeekDrawerState();
}

class _HomePeekDrawerState extends State<HomePeekDrawer> {
  final _playFocus = FocusNode(debugLabel: 'home_peek_play');

  void _onAwards() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    PremiosService.instance.addListener(_onAwards);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    PremiosService.instance.removeListener(_onAwards);
    _playFocus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      widget.onExit(PeekDrawerExit.up);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      widget.onExit(PeekDrawerExit.down);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.scale;
    final item = widget.item;
    final hasProgress = (item.playbackPositionTicks ?? 0) > 0;
    final remaining = peekRemainingLine(item, l10n);
    final isEpisode = item.type == 'Episode';
    final title = isEpisode ? (item.seriesName ?? item.name) : item.name;
    final episodeLine = isEpisode
        ? [
            if (item.parentIndexNumber != null && item.indexNumber != null)
              'T${item.parentIndexNumber}:E${item.indexNumber}',
            item.name,
          ].join(' · ')
        : null;
    final facts = homeRowModernMetadataLine(item);
    final rating = item.communityRating;
    final overview = (item.overview ?? '').trim();
    PremiosService.instance.request([item]);
    final awards = PremiosService.instance.awardsFor(item);
    final seal = AwardsVariant.drawer == 'selo' && awards != null;
    final awardLine = AwardsVariant.drawer == 'line' && awards != null && awards.line1.isNotEmpty;

    return Focus(
      onKeyEvent: _onKey,
      child: FocusTraversalGroup(
        child: Material(
          color: const Color(0xFF0E1016),
          elevation: 12,
          borderRadius: BorderRadius.circular(14 * s),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.imageUrl != null)
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: FractionallySizedBox(
                    widthFactor: 0.62,
                    alignment: Alignment.centerRight,
                    child: BoundedNetworkImage(
                      imageUrl: widget.imageUrl!,
                      fit: BoxFit.cover,
                      fadeInDuration: const Duration(milliseconds: 200),
                      maxWidth: 1280,
                    ),
                  ),
                ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Color(0xFF0E1016),
                        Color(0xFF0E1016),
                        Color(0xCC0E1016),
                        Color(0x000E1016),
                      ],
                      stops: [0, 0.36, 0.52, 0.8],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 6 * s,
                right: 6 * s,
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close),
                  color: Colors.white70,
                  onPressed: () => widget.onExit(PeekDrawerExit.dismissed),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(28 * s, 22 * s, 28 * s, 18 * s),
                child: FractionallySizedBox(
                  widthFactor: 0.46,
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [widget.rowTitle, ?remaining].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Colors.white60,
                          fontSize: 13 * s,
                        ),
                      ),
                      SizedBox(height: 6 * s),
                      if (seal) ...[
                        AwardSeal(awards: awards, scale: s),
                        SizedBox(height: 4 * s),
                      ],
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 30 * s,
                          height: 1.1,
                        ),
                      ),
                      if (episodeLine != null) ...[
                        SizedBox(height: 4 * s),
                        Text(
                          episodeLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white70,
                            fontSize: 15 * s,
                          ),
                        ),
                      ],
                      SizedBox(height: 8 * s),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: facts),
                            if (rating != null && rating > 0)
                              TextSpan(
                                text: '${facts.isEmpty ? '' : '   '}★ ${rating.toStringAsFixed(1)}',
                                style: const TextStyle(color: Color(0xFFF5C518)),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Colors.white70,
                          fontSize: 14 * s,
                        ),
                      ),
                      if (awardLine) ...[
                        SizedBox(height: 10 * s),
                        AwardLine(awards.line1, fontSize: 15 * s, weight: FontWeight.w700),
                        if (awards.line2.isNotEmpty)
                          Padding(
                            padding: EdgeInsets.only(left: 22 * s, top: 3 * s),
                            child: Text(awards.line2, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: const Color(0xFFC9B98F), fontSize: 13 * s)),
                          ),
                      ],
                      if (overview.isNotEmpty) ...[
                        SizedBox(height: 10 * s),
                        Flexible(
                          child: Text(
                            overview,
                            maxLines: awardLine || seal ? 3 : 4,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: 14.5 * s,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                      SizedBox(height: 16 * s),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _DrawerButton(
                            focusNode: _playFocus,
                            icon: Icons.play_arrow_rounded,
                            label: hasProgress ? l10n.resume : l10n.play,
                            onPressed: widget.onPlay,
                            scale: s,
                          ),
                          SizedBox(width: 12 * s),
                          _DrawerButton(
                            label: l10n.homePeekFullPage,
                            onPressed: widget.onOpen,
                            scale: s,
                          ),
                        ],
                      ),
                      SizedBox(height: 10 * s),
                      DefaultTextStyle(
                        style: TextStyle(color: Colors.white38, fontSize: 12 * s),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const _Kbd('↑'),
                            SizedBox(width: 6 * s),
                            Text(l10n.homePeekBackToRow),
                            SizedBox(width: 16 * s),
                            const _Kbd('↓'),
                            SizedBox(width: 6 * s),
                            Text(l10n.homePeekNextRow),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A pill button that turns white when focused, like the TV drawer's.
class _DrawerButton extends StatefulWidget {
  const _DrawerButton({
    required this.label,
    required this.onPressed,
    required this.scale,
    this.icon,
    this.focusNode,
  });

  final String label;
  final IconData? icon;
  final VoidCallback onPressed;
  final FocusNode? focusNode;
  final double scale;

  @override
  State<_DrawerButton> createState() => _DrawerButtonState();
}

class _DrawerButtonState extends State<_DrawerButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final lit = _focused || _hovered;
    final fg = lit ? Colors.black : Colors.white;
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(horizontal: 18 * s, vertical: 10 * s),
          decoration: BoxDecoration(
            color: lit ? Colors.white : Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: Colors.white.withValues(alpha: lit ? 1 : 0.28),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 20 * s, color: fg),
                SizedBox(width: 6 * s),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  color: fg,
                  fontSize: 15 * s,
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

class _Kbd extends StatelessWidget {
  const _Kbd(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text),
    );
  }
}
