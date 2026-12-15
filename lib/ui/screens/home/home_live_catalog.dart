import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/models/home_row.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import 'home_peek_stills.dart';
import 'home_row_card_image.dart';

/// Fork (Home F): a Home that feels alive on desktop. Four things, all ruled
/// by this one object so they never fight each other:
///
/// * A, a featured card: in every other poster row, one title chosen for this
///   visit lies down wide, its scenes passing slowly, its logo on top.
/// * B, breathing posters: now and then one poster on screen opens into a
///   scene of its film for a few seconds and closes again.
/// * C, a spotlight row: one row of new arrivals draws big wide cards.
/// * D, the living background behind the rows (drawn by the Home screen).
///
/// Everything here is a template a title has to fit first, so nothing
/// half-made reaches the screen: a featured or breathing title is a film or a
/// series of the library, not yet watched, with a backdrop, a logo and at
/// least one scene without text, and its scene is already decoded before the
/// card moves.
class HomeLiveCatalog extends ChangeNotifier with WidgetsBindingObserver {
  HomeLiveCatalog({required this.prefs, int? seed})
    : _random = math.Random(seed ?? DateTime.now().millisecondsSinceEpoch) {
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  final UserPreferences prefs;
  final math.Random _random;

  /// Rows with fewer cards than this don't get a featured card.
  static const minRowItems = 6;

  /// At most this many featured cards on one Home.
  static const maxFeatured = 3;

  /// A featured card sits at one of these places, never first, so every row
  /// still starts on a poster, and never past what fits on screen.
  static const featuredSlots = [1, 2, 3, 4];

  /// How long a poster stays open, how long the Home waits between two, and
  /// how long after a key or a scroll before one may open.
  static const breathHold = Duration(milliseconds: 6500);
  static const breathEvery = Duration(seconds: 9);
  static const breathQuietAfterKey = Duration(seconds: 10);
  static const breathQuietAfterScroll = Duration(seconds: 3);
  static const breathQuietAfterPointer = Duration(milliseconds: 1500);

  /// How much taller the spotlight row's cards are.
  static const spotlightScale = 1.3;

  /// Whether the live catalog runs at all: desktop, peek cards on, the user's
  /// switch on, and the system not asking for less motion.
  static bool enabledFor(UserPreferences prefs) =>
      !PlatformDetection.useMobileUi &&
      prefs.get(UserPreferences.homePeekCards) &&
      prefs.get(UserPreferences.homeLiveCatalog);

  // ---------------------------------------------------------------- template

  /// Whether [item] can be featured or breathe at all.
  static bool fitsTemplate(AggregatedItem item) =>
      item.serverId != 'seerr' &&
      (item.type == 'Movie' || item.type == 'Series') &&
      !item.isPlayed &&
      item.backdropImageTags.isNotEmpty &&
      (item.logoImageTag?.isNotEmpty ?? false);

  /// A featured title's weight: new to the library first, then rating, then
  /// how recent the release is.
  static double score(AggregatedItem item, DateTime now) {
    var s = item.communityRating ?? 6.0;
    final added = item.dateCreated;
    if (added != null && now.difference(added).inDays <= 14) s += 3;
    final premiere = item.premiereDate;
    if (premiere != null) {
      final days = now.difference(premiere).inDays;
      if (days >= 0 && days < 540) s += 2 * (1 - days / 540);
    }
    return s;
  }

  /// A small tag for a featured card: "new" for a title that came in the
  /// last two weeks, else its rating when it is a high one.
  static FeaturedTag? tagFor(AggregatedItem item, DateTime now) {
    final added = item.dateCreated;
    if (added != null && now.difference(added).inDays <= 14) {
      return FeaturedTag.isNew;
    }
    if ((item.communityRating ?? 0) >= 7.5) return FeaturedTag.rating;
    return null;
  }

  /// Rows a featured card or a breathing poster may live in: Modern poster
  /// rows of films and series. Continue Watching and the like already lie
  /// down, and the spotlight row is wide on its own.
  bool rowTakesPart(HomeRow row) =>
      !row.isLoading &&
      !row.isAudio &&
      isHomeRowModern(row, prefs) &&
      !isHomeFContinueRow(row, prefs) &&
      row.rowType != HomeRowType.libraryTiles &&
      row.rowType != HomeRowType.libraryTilesSmall &&
      row.id != _spotlightRowId;

  // ------------------------------------------------------------------- plan

  final Map<String, int?> _featured = {};
  final Map<String, String> _featuredItem = {};
  final Set<String> _featuredIds = {};
  String? _spotlightRowId;
  bool _spotlightDecided = false;
  Set<String> _heroIds = const {};

  String? get spotlightRowId => _spotlightRowId;

  /// Titles the hero shows right now. They are left out here so the same
  /// title is never on screen twice.
  set heroIds(Set<String> ids) => _heroIds = ids;

  /// Decides, once per visit, which row is the spotlight and where the
  /// featured cards go. Rows that are still loading are decided once they
  /// arrive; a decision, once made, stays for the visit. Returns whether the
  /// spotlight row changed, which changes row heights.
  bool plan(List<HomeRow> rows) {
    var spotlightChanged = false;
    if (!_spotlightDecided && rows.any((r) => !r.isLoading)) {
      for (final row in rows) {
        if (row.isLoading) continue;
        if (row.rowType != HomeRowType.latestMedia &&
            row.rowType != HomeRowType.recentlyReleased) {
          continue;
        }
        if (!isHomeRowModern(row, prefs) || row.isAudio) continue;
        if (row.items.length < minRowItems) continue;
        final fit = row.items.take(8).where(fitsTemplate).length;
        if (fit >= 5) {
          _spotlightRowId = row.id;
          spotlightChanged = true;
          break;
        }
      }
      // Only once every row has come in is "no spotlight" final.
      _spotlightDecided =
          _spotlightRowId != null || rows.every((r) => !r.isLoading);
    }

    final now = DateTime.now();
    var eligibleOrdinal = 0;
    for (final row in rows) {
      if (!rowTakesPart(row) || row.items.length < minRowItems) continue;
      eligibleOrdinal++;
      if (_featured.containsKey(row.id)) {
        // A row that came back with other items keeps its title where it
        // went, or loses the feature: a new pick mid-visit would move cards
        // under the user.
        final id = _featuredItem[row.id];
        final at = _featured[row.id];
        if (id != null &&
            at != null &&
            (at >= row.items.length || row.items[at].id != id)) {
          final moved = row.items.indexWhere((i) => i.id == id);
          final ok =
              featuredSlots.contains(moved) && fitsTemplate(row.items[moved]);
          _featured[row.id] = ok ? moved : null;
        }
        continue;
      }
      // Every other row, starting with the second one that takes part.
      if (eligibleOrdinal.isOdd ||
          _featured.values.whereType<int>().length >= maxFeatured) {
        _featured[row.id] = null;
        continue;
      }
      int? best;
      var bestScore = double.negativeInfinity;
      for (final slot in featuredSlots) {
        if (slot >= row.items.length) break;
        final item = row.items[slot];
        if (!fitsTemplate(item)) continue;
        if (_featuredIds.contains(item.id) || _heroIds.contains(item.id)) {
          continue;
        }
        // A little chance so the same titles don't always win.
        final s = score(item, now) + _random.nextDouble() * 1.5;
        if (s > bestScore) {
          bestScore = s;
          best = slot;
        }
      }
      _featured[row.id] = best;
      if (best != null) {
        _featuredIds.add(row.items[best].id);
        _featuredItem[row.id] = row.items[best].id;
      }
    }
    return spotlightChanged;
  }

  /// The place of the row's featured card, if it has one.
  int? featuredIndex(String rowId) => _featured[rowId];

  bool isSpotlight(String rowId) => rowId == _spotlightRowId;

  // ------------------------------------------------------------- breathing

  /// The card that is breathing now, by row and place.
  ({String rowId, int index, String itemId})? _breath;
  ({String rowId, int index, String itemId})? get breathing => _breath;

  final Set<String> _breathed = {};
  final Map<String, _Candidate> _candidates = {};
  Timer? _tick;
  Timer? _hold;
  DateTime _lastKey = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastScroll = DateTime.fromMillisecondsSinceEpoch(0);
  bool _appActive = true;
  bool _homeActive = true;

  /// What the Home screen knows and this object doesn't.
  String? Function()? focusedRowId;
  String? Function()? hoveredKey;
  bool Function()? busy;
  MediaServerClient? Function(AggregatedItem item)? clientFor;
  BuildContext? Function()? context;

  /// How open the card at [index] of [rowId] is on its own, 0 to 1.
  double baseOpen(String rowId, int index) {
    if (rowId == _spotlightRowId) return 1;
    if (_featured[rowId] == index) return 1;
    final b = _breath;
    if (b != null && b.rowId == rowId && b.index == index) return 1;
    return 0;
  }

  /// Whether the card at [index] of [rowId] cycles its scenes while nobody
  /// is on it: the featured card, the breathing one, and the first two of
  /// the spotlight row. The rest of the spotlight row keeps its backdrop, so
  /// a row of big cards doesn't ask for a dozen scene lists at once.
  bool cyclesScenes(String rowId, int index) =>
      _featured[rowId] == index ||
      (rowId == _spotlightRowId && index < 2) ||
      (_breath?.rowId == rowId && _breath?.index == index);

  void register(String key, _Candidate candidate) =>
      _candidates[key] = candidate;
  void unregister(String key, BuildContext context) {
    if (identical(_candidates[key]?.context, context)) _candidates.remove(key);
  }

  void noteScroll() {
    _lastScroll = DateTime.now();
    _endBreath();
  }

  set homeActive(bool value) {
    _homeActive = value;
    if (!value) _endBreath();
  }

  Offset? _pointer;
  DateTime _lastPointerMove = DateTime.fromMillisecondsSinceEpoch(0);

  void _onPointer(PointerEvent event) {
    if (event is PointerHoverEvent || event is PointerMoveEvent) {
      _pointer = event.position;
      _lastPointerMove = DateTime.now();
    }
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _lastKey = DateTime.now();
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (!_appActive) _endBreath();
  }

  /// Starts the breathing clock. Safe to call again.
  void start() {
    if (_tick != null) return;
    _scheduleTick();
  }

  void _scheduleTick() {
    _tick?.cancel();
    final jitter = Duration(milliseconds: _random.nextInt(3000));
    _tick = Timer(breathEvery + jitter, () async {
      _tick = null;
      await _tryBreath();
      if (!_disposed) _scheduleTick();
    });
  }

  bool get _quiet {
    final now = DateTime.now();
    final ctx = context?.call();
    final reduceMotion =
        ctx != null && (MediaQuery.maybeDisableAnimationsOf(ctx) ?? false);
    return enabledFor(prefs) &&
        !reduceMotion &&
        _appActive &&
        _homeActive &&
        !(busy?.call() ?? false) &&
        now.difference(_lastKey) > breathQuietAfterKey &&
        now.difference(_lastScroll) > breathQuietAfterScroll &&
        now.difference(_lastPointerMove) > breathQuietAfterPointer;
  }

  /// Picks one poster on screen that fits every rule, makes sure its scene
  /// is decoded, checks the rules again, and only then opens it.
  Future<void> _tryBreath() async {
    if (_breath != null || !_quiet) return;
    final pick = _pickCandidate();
    if (pick == null) return;
    final client = clientFor?.call(pick.item);
    final targetId = peekStillsTargetId(pick.item);
    if (client == null || targetId == null) return;
    // Tried once per visit, whether it works or not.
    _breathed.add(pick.item.id);
    final stills = await PeekStillsCache.instance.load(client, targetId);
    if (stills.isEmpty || _disposed) return;
    final ctx = pick.context;
    if (!ctx.mounted) return;
    try {
      await precacheImage(peekStillProvider(stills.first), ctx);
    } catch (_) {
      return;
    }
    if (_disposed || !ctx.mounted || !_quiet || !_stillFits(pick)) return;
    _breath = (rowId: pick.rowId, index: pick.index, itemId: pick.item.id);
    notifyListeners();
    _hold?.cancel();
    _hold = Timer(breathHold, _endBreath);
  }

  void _endBreath() {
    _hold?.cancel();
    _hold = null;
    if (_breath == null) return;
    _breath = null;
    if (!_disposed) notifyListeners();
  }

  /// Ends a breath in a row the moment focus walks into it, so the row the
  /// user is moving through never changes under them.
  void onRowFocused(String rowId) {
    if (_breath?.rowId == rowId) _endBreath();
  }

  _Candidate? _pickCandidate() {
    final fits = _candidates.values.where(_stillFits).toList();
    if (fits.isEmpty) return null;
    final now = DateTime.now();
    fits.sort((a, b) => score(b.item, now).compareTo(score(a.item, now)));
    // One of the three best, so it isn't always the same corner.
    return fits[_random.nextInt(math.min(3, fits.length))];
  }

  bool _stillFits(_Candidate c) {
    final ctx = c.context;
    if (!ctx.mounted) return false;
    if (!fitsTemplate(c.item)) return false;
    if (_breathed.contains(c.item.id) && _breath?.itemId != c.item.id) {
      return false;
    }
    if (_heroIds.contains(c.item.id) || _featuredIds.contains(c.item.id)) {
      return false;
    }
    final featured = _featured[c.rowId];
    if (featured != null && (c.index - featured).abs() <= 1) return false;
    if (c.rowId == _spotlightRowId) return false;
    if (focusedRowId?.call() == c.rowId) return false;
    if (hoveredKey?.call() == c.key) return false;
    return _fullyOnScreen(ctx, c.index);
  }

  /// The poster and the wider card it becomes both fit on screen, under the
  /// top bar and above the bottom edge.
  bool _fullyOnScreen(BuildContext ctx, int index) {
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final size = MediaQuery.sizeOf(ctx);
    final topLeft = box.localToGlobal(Offset.zero);
    final width = box.size.height * (16 / 9) * 0.82;
    // Never in the row the mouse rests on: the cards there would slide from
    // under it.
    final pointer = _pointer;
    if (pointer != null &&
        pointer.dy >= topLeft.dy - 24 &&
        pointer.dy <= topLeft.dy + box.size.height + 24) {
      return false;
    }
    return topLeft.dy >= 96 &&
        topLeft.dy + box.size.height <= size.height - 8 &&
        topLeft.dx >= 0 &&
        topLeft.dx + width <= size.width - 24;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _hold?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }
}

enum FeaturedTag { isNew, rating }

class _Candidate {
  const _Candidate({
    required this.key,
    required this.rowId,
    required this.index,
    required this.item,
    required this.context,
  });

  final String key;
  final String rowId;
  final int index;
  final AggregatedItem item;
  final BuildContext context;
}

/// Lets the live catalog know a poster is on screen and where, so a
/// breathing poster is only ever picked among cards the user can see.
class LiveCatalogProbe extends StatefulWidget {
  const LiveCatalogProbe({
    super.key,
    required this.live,
    required this.cardKey,
    required this.rowId,
    required this.index,
    required this.item,
    required this.child,
  });

  final HomeLiveCatalog live;
  final String cardKey;
  final String rowId;
  final int index;
  final AggregatedItem item;
  final Widget child;

  @override
  State<LiveCatalogProbe> createState() => _LiveCatalogProbeState();
}

class _LiveCatalogProbeState extends State<LiveCatalogProbe> {
  void _register() => widget.live.register(
    widget.cardKey,
    _Candidate(
      key: widget.cardKey,
      rowId: widget.rowId,
      index: widget.index,
      item: widget.item,
      context: context,
    ),
  );

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(LiveCatalogProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cardKey != widget.cardKey) {
      oldWidget.live.unregister(oldWidget.cardKey, context);
    }
    _register();
  }

  @override
  void dispose() {
    widget.live.unregister(widget.cardKey, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
