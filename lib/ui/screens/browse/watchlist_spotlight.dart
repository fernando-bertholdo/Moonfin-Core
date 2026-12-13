import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/services/seerr/seerr_api_models.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/fullscreen_backdrop_switcher.dart';

/// What the spotlight offers for a Watchlist title, from what Seerr knows.
enum WatchlistSpotlightAction { play, viewRequest, request }

WatchlistSpotlightAction watchlistActionFor(AggregatedItem item) {
  if (item.serverId != 'seerr') return WatchlistSpotlightAction.play;
  final status = item.rawData['SeerrStatus'] as int?;
  if (SeerrMediaStatus.isAvailable(status) &&
      (item.rawData['JellyfinId'] as String?)?.isNotEmpty == true) {
    return WatchlistSpotlightAction.play;
  }
  if (status == SeerrMediaStatus.pending ||
      status == SeerrMediaStatus.processing) {
    return WatchlistSpotlightAction.viewRequest;
  }
  return WatchlistSpotlightAction.request;
}

/// The Watchlist's header on wide screens: the focused title over its
/// backdrop, which shrinks to a slim bar as the grid scrolls up under it.
class WatchlistSpotlightDelegate extends SliverPersistentHeaderDelegate {
  final AggregatedItem? item;
  final String? backdropUrl;
  final String title;
  final int totalCount;
  final double topInset;
  final double expandedHeight;
  final double horizontalPadding;
  final void Function(WatchlistSpotlightAction action) onAction;
  final VoidCallback? onRemove;

  static const double barHeight = 60;

  const WatchlistSpotlightDelegate({
    required this.item,
    required this.backdropUrl,
    required this.title,
    required this.totalCount,
    required this.topInset,
    required this.expandedHeight,
    required this.horizontalPadding,
    required this.onAction,
    required this.onRemove,
  });

  @override
  double get maxExtent => math.max(expandedHeight, minExtent);

  @override
  double get minExtent => topInset + barHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final range = maxExtent - minExtent;
    final t = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    return WatchlistSpotlight(
      item: item,
      backdropUrl: backdropUrl,
      title: title,
      totalCount: totalCount,
      topInset: topInset,
      horizontalPadding: horizontalPadding,
      collapse: t,
      onAction: onAction,
      onRemove: onRemove,
    );
  }

  @override
  bool shouldRebuild(WatchlistSpotlightDelegate old) =>
      old.item != item ||
      old.backdropUrl != backdropUrl ||
      old.title != title ||
      old.totalCount != totalCount ||
      old.topInset != topInset ||
      old.expandedHeight != expandedHeight ||
      old.horizontalPadding != horizontalPadding ||
      (old.onRemove == null) != (onRemove == null);
}

class WatchlistSpotlight extends StatelessWidget {
  final AggregatedItem? item;
  final String? backdropUrl;
  final String title;
  final int totalCount;
  final double topInset;
  final double horizontalPadding;

  /// 0 fully open, 1 down to the slim bar.
  final double collapse;
  final void Function(WatchlistSpotlightAction action) onAction;
  final VoidCallback? onRemove;

  const WatchlistSpotlight({
    super.key,
    required this.item,
    required this.backdropUrl,
    required this.title,
    required this.totalCount,
    required this.topInset,
    required this.horizontalPadding,
    required this.collapse,
    required this.onAction,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bg = AppColorScheme.background;
    final infoOpacity = (1 - collapse * 1.8).clamp(0.0, 1.0);
    final barOpacity = ((collapse - 0.55) / 0.45).clamp(0.0, 1.0);
    final item = this.item;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: bg),
          if (backdropUrl != null)
            FullscreenBackdropSwitcher(
              imageUrl: backdropUrl,
              duration: const Duration(milliseconds: 450),
              alignment: const Alignment(0, -0.45),
            ),
          // Darken towards the text on the left, the toolbar on top and the
          // grid below, so the poster grid meets the page colour.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  bg.withAlpha(242),
                  bg.withAlpha(179),
                  bg.withAlpha(34),
                ],
                stops: const [0, 0.34, 0.7],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [bg, bg.withAlpha(0)],
                stops: const [0, 0.45],
              ),
            ),
          ),
          // Keeps the toolbar readable over a bright backdrop.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: topInset + 90,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bg.withAlpha(204), bg.withAlpha(0)],
                ),
              ),
            ),
          ),
          // Collapsed, the backdrop is only a dim strip behind the bar.
          if (barOpacity > 0)
            ColoredBox(color: bg.withAlpha((barOpacity * 150).round())),
          if (item != null && infoOpacity > 0)
            Positioned(
              left: horizontalPadding,
              right: horizontalPadding,
              bottom: 22,
              child: IgnorePointer(
                ignoring: infoOpacity < 0.5,
                child: Opacity(
                  opacity: infoOpacity,
                  child: Transform.translate(
                    offset: Offset(0, -30 * collapse),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 660),
                        child: _SpotlightInfo(
                          key: ValueKey(item.id),
                          item: item,
                          kicker: totalCount > 0
                              ? '$title · ${l10n.totalCountItems(totalCount)}'
                              : title,
                          onAction: onAction,
                          onRemove: onRemove,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (item != null && barOpacity > 0)
            Positioned(
              left: horizontalPadding,
              right: horizontalPadding,
              top: topInset,
              height: WatchlistSpotlightDelegate.barHeight,
              child: IgnorePointer(
                ignoring: barOpacity < 0.8,
                child: Opacity(
                  opacity: barOpacity,
                  child: _SpotlightBar(
                    item: item,
                    title: title,
                    onAction: onAction,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SpotlightInfo extends StatelessWidget {
  final AggregatedItem item;
  final String kicker;
  final void Function(WatchlistSpotlightAction action) onAction;
  final VoidCallback? onRemove;

  const _SpotlightInfo({
    super.key,
    required this.item,
    required this.kicker,
    required this.onAction,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final action = watchlistActionFor(item);
    final overview = item.overview?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          kicker,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: Colors.white.withAlpha(166),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 40,
            height: 1.08,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        _MetaLine(item: item, action: action),
        if (overview.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            overview,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              height: 1.5,
              color: Colors.white.withAlpha(209),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SpotlightButton(
              key: const ValueKey('watchlist_spotlight_primary'),
              label: _actionLabel(l10n, action),
              icon: _actionIcon(action),
              filled: true,
              onPressed: () => onAction(action),
            ),
            if (onRemove != null)
              SpotlightButton(
                key: const ValueKey('watchlist_spotlight_remove'),
                label: l10n.removeFromWatchlist,
                icon: Icons.remove_rounded,
                onPressed: onRemove!,
              ),
          ],
        ),
      ],
    );
  }
}

class _SpotlightBar extends StatelessWidget {
  final AggregatedItem item;
  final String title;
  final void Function(WatchlistSpotlightAction action) onAction;

  const _SpotlightBar({
    required this.item,
    required this.title,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final action = watchlistActionFor(item);
    final meta = [
      ?item.productionYear?.toString(),
      ?_runtime(item),
    ].join(' · ');
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Colors.white.withAlpha(140),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Container(width: 1, height: 18, color: Colors.white24),
        ),
        Flexible(
          child: Text(
            item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(width: 12),
          Text(
            meta,
            style: TextStyle(fontSize: 13, color: Colors.white.withAlpha(150)),
          ),
        ],
        const Spacer(),
        SpotlightButton(
          label: _actionLabel(l10n, action),
          icon: _actionIcon(action),
          filled: true,
          compact: true,
          // The bar's button mirrors the one above, which keeps focus.
          canFocus: false,
          onPressed: () => onAction(action),
        ),
      ],
    );
  }
}

class _MetaLine extends StatelessWidget {
  final AggregatedItem item;
  final WatchlistSpotlightAction action;

  const _MetaLine({required this.item, required this.action});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = switch (action) {
      WatchlistSpotlightAction.play when item.serverId == 'seerr' => (
        l10n.seerrAvailableStatus,
        const Color(0xFF3ECF8E),
      ),
      WatchlistSpotlightAction.viewRequest => (
        l10n.seerrRequestedStatus,
        const Color(0xFFF5B544),
      ),
      _ => null,
    };
    final text = TextStyle(fontSize: 14, color: Colors.white.withAlpha(214));
    final rating = item.communityRating;
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (status != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: status.$2.withAlpha(46),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              status.$1,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: status.$2,
              ),
            ),
          ),
        if (item.productionYear != null)
          Text('${item.productionYear}', style: text),
        if (_runtime(item) case final r?) Text(r, style: text),
        if (item.genres.isNotEmpty)
          Text(item.genres.take(3).join(' · '), style: text),
        if (item.officialRating case final r? when r.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white38),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              r,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        if (rating != null && rating > 0)
          Text(
            '★ ${rating.toStringAsFixed(1)}',
            style: text.copyWith(color: const Color(0xFFFFD166)),
          ),
      ],
    );
  }
}

String? _runtime(AggregatedItem item) {
  if (item.type == 'Series') return null;
  final rt = item.runtime;
  if (rt == null || rt.inMinutes <= 0) return null;
  final h = rt.inHours;
  final m = rt.inMinutes % 60;
  return h > 0 ? '${h}h ${m.toString().padLeft(2, '0')}m' : '${m}m';
}

String _actionLabel(AppLocalizations l10n, WatchlistSpotlightAction action) =>
    switch (action) {
      WatchlistSpotlightAction.play => l10n.play,
      WatchlistSpotlightAction.viewRequest => l10n.seerrRequestedStatus,
      WatchlistSpotlightAction.request => l10n.request,
    };

IconData _actionIcon(WatchlistSpotlightAction action) => switch (action) {
  WatchlistSpotlightAction.play => Icons.play_arrow_rounded,
  WatchlistSpotlightAction.viewRequest => Icons.schedule_rounded,
  WatchlistSpotlightAction.request => Icons.add_rounded,
};

/// A pill button for the spotlight: white when [filled], glass otherwise.
class SpotlightButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final bool filled;
  final bool compact;
  final bool canFocus;
  final VoidCallback onPressed;

  const SpotlightButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.compact = false,
    this.canFocus = true,
  });

  @override
  State<SpotlightButton> createState() => _SpotlightButtonState();
}

class _SpotlightButtonState extends State<SpotlightButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final height = widget.compact ? 36.0 : 44.0;
    final lit = _focused || _hovered;
    final fg = widget.filled ? const Color(0xFF111111) : Colors.white;
    final bgColor = widget.filled
        ? (lit ? Colors.white : Colors.white.withAlpha(235))
        : Colors.white.withAlpha(lit ? 64 : 31);
    final button = FocusableActionDetector(
      enabled: true,
      descendantsAreFocusable: false,
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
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
        child: AnimatedScale(
          scale: _focused ? 1.05 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: height,
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 14 : 20),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(
                color: _focused
                    ? AppColorScheme.accent
                    : (widget.filled ? Colors.transparent : Colors.white30),
                width: _focused ? 2 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: widget.compact ? 18 : 20, color: fg),
                const SizedBox(width: 8),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: widget.compact ? 14 : 15,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return widget.canFocus ? button : ExcludeFocus(child: button);
  }
}

/// Fork (Minha lista "painel"): which titles the list shows.
enum WatchlistFilter { all, available, requested }

bool watchlistFilterKeeps(WatchlistFilter filter, AggregatedItem item) =>
    switch (filter) {
      WatchlistFilter.all => true,
      WatchlistFilter.available =>
        watchlistActionFor(item) == WatchlistSpotlightAction.play,
      WatchlistFilter.requested =>
        watchlistActionFor(item) == WatchlistSpotlightAction.viewRequest,
    };

/// When [item] entered the list and from where, as the panel's kick says it,
/// or null when the homelab didn't say.
String? watchlistAddedLabel(
  AppLocalizations l10n,
  AggregatedItem item, {
  DateTime? now,
}) {
  final added = DateTime.tryParse(
    item.rawData['MyListAddedAt']?.toString() ?? '',
  )?.toLocal();
  final source = item.rawData['MyListSource']?.toString();
  final via = switch (source) {
    'letterboxd' => l10n.myListViaLetterboxd,
    'moonfin' => l10n.myListViaMoonfin,
    _ => null,
  };
  String? when;
  if (added != null) {
    final today = DateUtils.dateOnly(now ?? DateTime.now());
    final days = today.difference(DateUtils.dateOnly(added)).inDays;
    when = switch (days) {
      <= 0 => l10n.myListAddedToday,
      1 => l10n.myListAddedYesterday,
      < 60 => l10n.myListAddedDaysAgo(days),
      _ => l10n.myListAddedMonthsAgo(days ~/ 30),
    };
  }
  if (when == null && via == null) return null;
  return [?when, ?via].join(' · ');
}

/// Fork (Minha lista "painel"): the fixed panel left of the grid. The focused
/// title's still, one poster tall so it lines up with the grid's first row,
/// then the words: when it entered the list, the title, one meta line, the
/// plot and what can be done with it.
class WatchlistPanel extends StatelessWidget {
  final AggregatedItem? item;
  final String? backdropUrl;
  final double stillHeight;
  final void Function(WatchlistSpotlightAction action) onAction;
  final VoidCallback? onRemove;

  const WatchlistPanel({
    super.key,
    required this.item,
    required this.backdropUrl,
    required this.stillHeight,
    required this.onAction,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final item = this.item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: stillHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.white.withAlpha(13)),
                if (backdropUrl != null)
                  FullscreenBackdropSwitcher(
                    imageUrl: backdropUrl,
                    duration: const Duration(milliseconds: 300),
                    alignment: const Alignment(0, -0.3),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        if (item != null)
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, ?current],
              ),
              child: _PanelInfo(
                key: ValueKey('${item.serverId}|${item.id}'),
                item: item,
                kick: watchlistAddedLabel(l10n, item),
                onAction: onAction,
                onRemove: onRemove,
              ),
            ),
          ),
      ],
    );
  }
}

class _PanelInfo extends StatelessWidget {
  final AggregatedItem item;
  final String? kick;
  final void Function(WatchlistSpotlightAction action) onAction;
  final VoidCallback? onRemove;

  const _PanelInfo({
    super.key,
    required this.item,
    required this.kick,
    required this.onAction,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final action = watchlistActionFor(item);
    final overview = item.overview?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (kick != null) ...[
          Text(
            kick!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: Colors.white.withAlpha(150),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 30,
            height: 1.1,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        _MetaLine(item: item, action: action),
        if (item.serverId == 'seerr' &&
            action == WatchlistSpotlightAction.request) ...[
          const SizedBox(height: 8),
          Text(
            l10n.myListNotRequested,
            style: TextStyle(fontSize: 13, color: Colors.white.withAlpha(140)),
          ),
        ],
        // The plot takes what room is left, in whole lines (up to four), so
        // the buttons always stay in view on a short window.
        Expanded(
          child: overview.isEmpty
              ? const SizedBox.shrink()
              : LayoutBuilder(
                  builder: (context, constraints) {
                    const style = TextStyle(fontSize: 14.5, height: 1.5);
                    final line = MediaQuery.textScalerOf(context)
                        .scale(style.fontSize! * style.height!);
                    final lines = ((constraints.maxHeight - 12) / line)
                        .floor()
                        .clamp(0, 4);
                    if (lines == 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        overview,
                        maxLines: lines,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(
                          color: Colors.white.withAlpha(209),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SpotlightButton(
              key: const ValueKey('watchlist_panel_primary'),
              label: _actionLabel(l10n, action),
              icon: _actionIcon(action),
              filled: true,
              onPressed: () => onAction(action),
            ),
            if (onRemove != null)
              SpotlightButton(
                key: const ValueKey('watchlist_panel_remove'),
                label: l10n.removeFromWatchlist,
                icon: Icons.remove_rounded,
                onPressed: onRemove!,
              ),
          ],
        ),
      ],
    );
  }
}

/// Fork (Minha lista "painel"): the title with its count, and under it the
/// filter chips with the order the list is in.
class WatchlistPanelHeader extends StatelessWidget {
  final String title;
  final int totalCount;
  final WatchlistFilter filter;
  final ValueChanged<WatchlistFilter> onFilter;

  const WatchlistPanelHeader({
    super.key,
    required this.title,
    required this.totalCount,
    required this.filter,
    required this.onFilter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final labels = {
      WatchlistFilter.all: l10n.myListFilterAll,
      WatchlistFilter.available: l10n.myListFilterAvailable,
      WatchlistFilter.requested: l10n.myListFilterRequested,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            if (totalCount > 0) ...[
              const SizedBox(width: 14),
              Text(
                l10n.myListTitlesCount(totalCount),
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.white.withAlpha(140),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in WatchlistFilter.values)
              _FilterChip(
                key: ValueKey('watchlist_filter_${f.name}'),
                label: labels[f]!,
                selected: f == filter,
                onPressed: () => onFilter(f),
              ),
            const SizedBox(width: 4),
            Icon(
              Icons.swap_vert_rounded,
              size: 18,
              color: Colors.white.withAlpha(140),
            ),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '${l10n.myListOrderLabel}: '),
                  TextSpan(
                    text: l10n.myListOrderNewest,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              style: TextStyle(
                fontSize: 14,
                color: Colors.white.withAlpha(150),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _FilterChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const _FilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  @override
  State<_FilterChip> createState() => _FilterChipState();
}

class _FilterChipState extends State<_FilterChip> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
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
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white
                : Colors.white.withAlpha(_hovered || _focused ? 46 : 20),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _focused ? AppColorScheme.accent : Colors.transparent,
              width: 2,
            ),
          ),
          // As wide as its label, whatever room the row leaves.
          child: Align(
            widthFactor: 1,
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? const Color(0xFF111111) : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
