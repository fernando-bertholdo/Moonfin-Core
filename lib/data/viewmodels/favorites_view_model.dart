import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart' hide ImageType;

import '../../preference/preference_constants.dart';
import '../../preference/user_preferences.dart';
import '../../util/network_errors.dart';
import '../models/aggregated_item.dart';
import '../repositories/mdblist_repository.dart';
import '../repositories/seerr_repository.dart';
import '../services/seerr/seerr_api_models.dart';
import '../services/user_data_sync.dart';
import '../utils/blocked_ratings.dart';
import '../utils/bounded_concurrency.dart';
import '../services/pedidos/my_list_order.dart';

enum FavoritesState { loading, ready, error }

class FavoritesViewModel extends ChangeNotifier {
  final MediaServerClient _client;
  final UserPreferences _prefs;
  final MdbListRepository _mdbListRepository;

  static const _rowLimit = 30;
  static const _prefKey = 'favorites';
  static const _browseFields =
      'Type,UserData,CommunityRating,OfficialRating,RunTimeTicks,ProductionYear,Status,ImageTags,BackdropImageTags,ParentBackdropItemId,ParentBackdropImageTags,CriticRating,MediaStreams';

  static const List<FavoriteTypeFilter> rowTypes = [
    FavoriteTypeFilter.movie,
    FavoriteTypeFilter.series,
    FavoriteTypeFilter.episode,
    FavoriteTypeFilter.collection,
    FavoriteTypeFilter.person,
    FavoriteTypeFilter.musicVideo,
    FavoriteTypeFilter.musicArtist,
    FavoriteTypeFilter.musicAlbum,
    FavoriteTypeFilter.audio,
    FavoriteTypeFilter.watchlist,
  ];

  /// Set when the screen shows a single kind, such as the Watchlist on its
  /// own. Null shows every kind.
  final FavoriteTypeFilter? only;

  /// The kinds this screen loads, in tab order.
  List<FavoriteTypeFilter> get types => only == null ? rowTypes : [only!];

  FavoritesState _state = FavoritesState.loading;
  FavoritesState get state => _state;

  Map<FavoriteTypeFilter, List<AggregatedItem>> _rowItems = {};
  Map<FavoriteTypeFilter, List<AggregatedItem>> get rowItems => _rowItems;

  int get totalCount => only != null
      ? rowTotalCount(only!)
      : _viewStyle == FavoritesViewStyle.home
      ? _rowItems.values.fold(0, (sum, list) => sum + list.length)
      : _gridTotalCount;

  late LibrarySortBy _sortBy;
  LibrarySortBy get sortBy => _sortBy;

  late SortDirection _sortDirection;
  SortDirection get sortDirection => _sortDirection;

  late ImageType _imageType;
  ImageType get imageType => _imageType;

  late PosterSize _posterSize;
  PosterSize get posterSize => _posterSize;

  Object? _error;
  Object? get error => _error;
  bool _isNetworkError = false;
  bool get isNetworkError => _isNetworkError;

  AggregatedItem? _focusedItem;
  AggregatedItem? get focusedItem => _focusedItem;

  Map<String, double> _focusedRatings = const {};
  Map<String, double> get focusedRatings => _focusedRatings;

  ImageApi get imageApi => _client.imageApi;

  late FavoritesViewStyle _viewStyle;
  FavoritesViewStyle get viewStyle => _viewStyle;

  List<AggregatedItem> _gridItems = const [];
  List<AggregatedItem> get gridItems => _gridItems;

  int _gridTotalCount = 0;
  int get gridTotalCount => _gridTotalCount;

  bool _loadingMoreGrid = false;
  bool get loadingMoreGrid => _loadingMoreGrid;

  /// Rows are paged from what the server handed over rather than from what is
  /// on screen, because a page thinned by the ratings filter would otherwise
  /// rewind the cursor and ask for rows it already has.
  int _gridFetchedCount = 0;
  final Map<FavoriteTypeFilter, int> _rowFetchedCounts = {};
  int _watchlistPages = 0;
  int _watchlistLibraryCount = 0;

  /// Watchlist request cards waiting for their detail, which is read once
  /// they're in the row so the screen doesn't wait on it.
  List<AggregatedItem> _requestCardsToEnrich = const [];
  int _loadGeneration = 0;
  bool _disposed = false;

  bool get hasMoreGrid => _gridFetchedCount < _gridTotalCount;

  final Map<FavoriteTypeFilter, int> _rowTotalCounts = {};
  final Set<FavoriteTypeFilter> _inFlightPagingRowTypes = {};

  /// Total number of favorites of [type] on the server, used for tab labels.
  /// Falls back to the number of items already loaded when unknown.
  int rowTotalCount(FavoriteTypeFilter type) =>
      _rowTotalCounts[type] ?? (_rowItems[type]?.length ?? 0);

  FavoritesViewModel({
    required MediaServerClient client,
    required UserPreferences prefs,
    required MdbListRepository mdbListRepository,
    this.only,
  }) : _client = client,
       _prefs = prefs,
       _mdbListRepository = mdbListRepository {
    _sortBy = _prefs.get(UserPreferences.librarySortBy(_prefKey));
    _sortDirection = _prefs.get(UserPreferences.librarySortDirection(_prefKey));
    _imageType = _prefs.get(UserPreferences.libraryImageType(_prefKey));
    _posterSize = _prefs.resolveScreenPosterSize(
      UserPreferences.favoritesPosterSize,
    );
    // A single kind has nothing to group, and the library grid can't page
    // the Watchlist, so it always shows as its own tab.
    _viewStyle = only != null
        ? FavoritesViewStyle.home
        : _prefs.get(UserPreferences.favoritesViewStyle);
    userDataSync.addListener(_onUserDataChanged);
  }

  /// Repaints the watched ticks in place when something here is played or
  /// unfavourited, on this device or another one.
  void _onUserDataChanged() {
    var changed = false;

    Map<FavoriteTypeFilter, List<AggregatedItem>>? rows;
    _rowItems.forEach((type, items) {
      final patched = userDataSync.applyAll(items);
      if (identical(patched, items)) return;
      rows ??= Map.of(_rowItems);
      rows![type] = patched;
    });
    if (rows != null) {
      _rowItems = rows!;
      changed = true;
    }

    final grid = userDataSync.applyAll(_gridItems);
    if (!identical(grid, _gridItems)) {
      _gridItems = grid;
      changed = true;
    }

    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    userDataSync.removeListener(_onUserDataChanged);
    super.dispose();
  }

  void setFocusedItem(AggregatedItem? item) {
    _focusedItem = item;
    _focusedRatings = const {};
    notifyListeners();
    if (item != null) _loadFocusedRatings(item);
  }

  Future<void> setViewStyle(FavoritesViewStyle value) async {
    if (_viewStyle == value) return;
    _viewStyle = value;
    await _prefs.set(UserPreferences.favoritesViewStyle, value);
    await load();
  }

  Future<void> _loadFocusedRatings(AggregatedItem item) async {
    if (!_prefs.get(UserPreferences.enableAdditionalRatings)) return;
    final ratings = await _mdbListRepository.getRatingsForItem(
      item,
      episodeRatingsEnabled: _prefs.canFetchEpisodeRatings,
    );
    if (ratings != null && ratings.isNotEmpty && _focusedItem?.id == item.id) {
      _focusedRatings = ratings;
      notifyListeners();
    }
  }

  Future<void> load() async {
    _state = FavoritesState.loading;
    _rowItems = {};
    _rowTotalCounts.clear();
    _rowFetchedCounts.clear();
    _watchlistPages = 0;
    _watchlistLibraryCount = 0;
    _requestCardsToEnrich = const [];
    final generation = ++_loadGeneration;
    _gridItems = const [];
    _gridTotalCount = 0;
    _gridFetchedCount = 0;
    notifyListeners();

    try {
      if (_viewStyle == FavoritesViewStyle.home) {
        final results = await Future.wait(
          types.map((type) => _fetchRowItems(type, startIndex: 0)),
        );
        // A load started while this one waited has its own rows, and this
        // one's Watchlist stopped short when it saw that.
        if (generation != _loadGeneration) return;
        final map = <FavoriteTypeFilter, List<AggregatedItem>>{};
        final loaded = types;
        for (var i = 0; i < loaded.length; i++) {
          if (results[i].$1.isNotEmpty) {
            map[loaded[i]] = results[i].$1;
            _rowTotalCounts[loaded[i]] = results[i].$2;
          }
        }
        _rowItems = map;
        _enrichRequestCards();
      } else {
        await _fetchGridPage(0);
      }
      _state = FavoritesState.ready;
    } catch (e) {
      if (generation != _loadGeneration) return;
      _error = e;
      _isNetworkError = isNetworkException(e);
      _state = FavoritesState.error;
    }
    notifyListeners();
  }

  Future<(List<AggregatedItem>, int)> _fetchRowItems(
    FavoriteTypeFilter type, {
    int startIndex = 0,
  }) async {
    if (type == FavoriteTypeFilter.watchlist) return _fetchWatchlist();
    try {
      final sortValue = _sortBy.apiValue;
      final sortOrder = _sortDirection == SortDirection.ascending
          ? 'Ascending'
          : 'Descending';
      Map<String, dynamic> response;
      try {
        response = await _client.itemsApi.getItems(
          sortBy: sortValue,
          sortOrder: sortOrder,
          startIndex: startIndex,
          limit: _rowLimit,
          recursive: true,
          isFavorite: true,
          includeItemTypes: type.itemTypes,
          fields: _browseFields,
        );
      } on DioException catch (e) {
        final statusCode = e.response?.statusCode ?? 0;
        if (statusCode < 500) rethrow;
        final fallbackSort = sortValue.toLowerCase().contains('isfolder')
            ? 'SortName'
            : sortValue;
        response = await _client.itemsApi.getItems(
          sortBy: fallbackSort,
          sortOrder: sortOrder,
          startIndex: startIndex,
          limit: _rowLimit,
          recursive: true,
          isFavorite: true,
          includeItemTypes: type.itemTypes,
          fields: _browseFields,
          enableTotalRecordCount: false,
        );
      }
      final rawItems = (response['Items'] as List?) ?? [];
      final items = rawItems
          .cast<Map<String, dynamic>>()
          .map(
            (raw) => AggregatedItem(
              id: raw['Id']?.toString() ?? '',
              serverId: _client.baseUrl,
              rawData: raw,
            ),
          )
          .toList();
      _rowFetchedCounts[type] = startIndex + rawItems.length;
      final totalCount = response['TotalRecordCount'] as int? ?? items.length;
      return (withoutBlockedItems(items), totalCount);
    } catch (_) {
      return (const <AggregatedItem>[], 0);
    }
  }

  /// The next page of the watchlist. Silo's first page leads with the
  /// titles the library has; the rest come from the requests watchlist
  /// (Seerr's, or Silo's titles the library lacks) as request cards. A
  /// reload while it waits leaves the paging state to the new load.
  Future<(List<AggregatedItem>, int)> _fetchWatchlist() async {
    final type = FavoriteTypeFilter.watchlist;
    final generation = _loadGeneration;
    bool stale() => generation != _loadGeneration;
    final library = <AggregatedItem>[];
    if (_client.serverType == ServerType.silo && _watchlistPages == 0) {
      try {
        // Every library title, 200 at a time.
        const pageSize = 200;
        for (var start = 0; ; start += pageSize) {
          final response = await _client.itemsApi.getItems(
            recursive: true,
            filters: const ['IsInWatchlist'],
            includeItemTypes: const ['Movie', 'Series'],
            startIndex: start,
            limit: pageSize,
            fields: _browseFields,
          );
          final raws = (response['Items'] as List? ?? const [])
              .cast<Map<String, dynamic>>();
          library.addAll(
            withoutBlockedItems([
              for (final raw in raws)
                AggregatedItem(
                  id: raw['Id']?.toString() ?? '',
                  serverId: _client.baseUrl,
                  rawData: raw,
                ),
            ]),
          );
          if (raws.length < pageSize) break;
        }
      } catch (_) {}
      if (stale()) return (library, library.length);
      _rowFetchedCounts[type] = library.length;
    }
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.ensureInitialized();
      if (!repo.isAvailable) return (library, library.length);
      if (_watchlistNewestFirst && _watchlistPages == 0) {
        return await _fetchWholeWatchlistNewestFirst(repo, library, stale);
      }
      final page = await repo.getWatchlist(page: _watchlistPages + 1);
      if (stale()) return (library, library.length);
      final before = _rowFetchedCounts[type] ?? 0;
      // The library titles Silo listed ahead of the first page.
      if (_watchlistPages == 0) _watchlistLibraryCount = before;
      _watchlistPages = page.page;
      final fetched = before + page.results.length;
      _rowFetchedCounts[type] = fetched;
      final more = page.page < page.totalPages;
      // A card filled in on an earlier visit shows filled in right away, so
      // only the titles not seen before wait for their detail.
      final requestCards = withoutUnratedOrBlockedItems([
        for (final item in page.results)
          _filledCards[_filledCardKey(_requestCard(item))] ??
              _requestCard(item),
      ]);
      _requestCardsToEnrich = [
        for (final card in requestCards)
          if (!_filledCards.containsKey(_filledCardKey(card))) card,
      ];
      return (
        [...library, ...requestCards],
        // The whole watchlist when Seerr says how long it is, so the count
        // shown isn't only what has loaded so far. One past what has loaded
        // keeps the paging going when it doesn't.
        math.max(
          more ? fetched + 1 : fetched,
          _watchlistLibraryCount + page.totalResults,
        ),
      );
    } catch (_) {
      return (library, library.length);
    }
  }

  /// Fork: "Minha lista" reads newest first. Seerr only pages its watchlist
  /// in insertion order, so the whole list comes in at once and is sorted by
  /// the homelab's order (see my_list_order.dart). Each card keeps when it
  /// entered the list and from where, for the panel.
  bool get _watchlistNewestFirst =>
      only == FavoriteTypeFilter.watchlist &&
      _client.serverType != ServerType.silo;

  static const _maxWatchlistPages = 40;

  Future<(List<AggregatedItem>, int)> _fetchWholeWatchlistNewestFirst(
    SeerrRepository repo,
    List<AggregatedItem> library,
    bool Function() stale,
  ) async {
    const type = FavoriteTypeFilter.watchlist;
    final orderFuture = fetchMyListOrder(_client);
    final results = <SeerrDiscoverItem>[];
    var totalPages = 1;
    var totalResults = 0;
    for (
      var page = 1;
      page <= totalPages && page <= _maxWatchlistPages;
      page++
    ) {
      final next = await repo.getWatchlist(page: page);
      if (stale()) return (library, library.length);
      results.addAll(next.results);
      totalPages = next.totalPages;
      totalResults = next.totalResults;
      if (next.results.isEmpty) break;
    }
    final order = await orderFuture;
    if (stale()) return (library, library.length);
    final entries = {
      for (final e in order ?? const <MyListOrderEntry>[]) e.key: e,
    };
    final sorted = sortNewestFirst<SeerrDiscoverItem>(
      results,
      order,
      (item) => myListKey(item.mediaType, item.id),
    );
    _watchlistPages = totalPages;
    final cards = withoutUnratedOrBlockedItems([
      for (final item in sorted)
        _withListEntry(
          _filledCards[_filledCardKey(_requestCard(item))] ??
              _requestCard(item),
          entries[myListKey(item.mediaType, item.id)],
        ),
    ]);
    _requestCardsToEnrich = [
      for (final card in cards)
        if (!_filledCards.containsKey(_filledCardKey(card))) card,
    ];
    // Seerr's count for the header; nothing is left to page.
    final total = library.length + math.max<int>(results.length, totalResults);
    _rowFetchedCounts[type] = total;
    return ([...library, ...cards], total);
  }

  static AggregatedItem _withListEntry(
    AggregatedItem card,
    MyListOrderEntry? entry,
  ) {
    if (entry == null) return card;
    return AggregatedItem(
      id: card.id,
      serverId: card.serverId,
      rawData: {
        ...card.rawData,
        'MyListAddedAt': ?entry.addedAt?.toIso8601String(),
        'MyListSource': ?entry.source,
      },
    );
  }

  /// Each lookup waits out its own request, so no more than this many hold
  /// Silo's six request slots at once and the rest stay free for the screen.
  static const _requestCardConcurrency = 3;

  /// Request cards already filled in from their detail, kept for the life of
  /// the app so opening the Watchlist again doesn't look every title up anew.
  /// Keyed by server as well, since two servers can point at different
  /// Seerrs. Oldest entries go first once it's full.
  static final Map<String, AggregatedItem> _filledCards = {};
  static const _filledCardLimit = 1000;

  String _filledCardKey(AggregatedItem card) =>
      '${_client.baseUrl}|${_requestCardKey(card)}';

  void _rememberFilledCard(AggregatedItem card) {
    final key = _filledCardKey(card);
    _filledCards.remove(key);
    _filledCards[key] = card;
    while (_filledCards.length > _filledCardLimit) {
      _filledCards.remove(_filledCards.keys.first);
    }
  }

  @visibleForTesting
  static void clearFilledCards() => _filledCards.clear();

  /// A Watchlist card for a title the library lacks, from what the watchlist
  /// lists. Silo's includes the age rating, so the card is filtered right
  /// away, and one with no rating stays out while any rating is blocked. The
  /// backdrop and runtime come later from [_enrichRequestCards].
  AggregatedItem _requestCard(SeerrDiscoverItem item) {
    final date = _text(item.releaseDate) ?? _text(item.firstAirDate);
    final voteAverage = item.voteAverage;
    return AggregatedItem(
      id: item.id.toString(),
      serverId: 'seerr',
      rawData: {
        // Fork: our Letterboxd sync stores HTML-escaped titles.
        'Name': _unescape(item.displayTitle),
        'Type': item.mediaType == 'tv' ? 'Series' : 'Movie',
        'Overview': item.overview ?? '',
        'PosterPath': item.posterPath ?? '',
        'BackdropPath': item.backdropPath ?? '',
        'SeerrMediaType': item.mediaType,
        'ProductionYear': ?_year(date),
        'OfficialRating': ?_text(item.contentRating),
        if (voteAverage != null && voteAverage > 0)
          'CommunityRating': voteAverage,
      },
    );
  }

  /// Reads each waiting request card's detail and swaps the filled-in card
  /// into the Watchlist row as soon as it arrives, so a slow lookup only holds
  /// back its own card. A reload drops the rest of the batch, and a failed
  /// lookup leaves the card as it was.
  void _enrichRequestCards() {
    final cards = _requestCardsToEnrich;
    _requestCardsToEnrich = const [];
    if (cards.isEmpty) return;
    final generation = _loadGeneration;
    bool stale() => _disposed || generation != _loadGeneration;
    unawaited(() async {
      try {
        final repo = await GetIt.instance.getAsync<SeerrRepository>();
        await mapBounded(cards, _requestCardConcurrency, (card) async {
          if (stale()) return null;
          final filled = await _withDetail(repo, card);
          if (filled != null) _rememberFilledCard(filled);
          if (filled != null && !stale()) _swapRequestCard(filled);
          return filled;
        });
      } catch (_) {}
    }());
  }

  void _swapRequestCard(AggregatedItem filled) {
    const type = FavoriteTypeFilter.watchlist;
    final row = _rowItems[type];
    if (row == null) return;
    final key = _requestCardKey(filled);
    _rowItems[type] = withoutBlockedItems([
      for (final item in row)
        item.serverId == 'seerr' && _requestCardKey(item) == key
            ? filled
            : item,
    ]);
    notifyListeners();
  }

  /// [card] with the name, poster, backdrop, overview, date, age rating and
  /// (for a movie) runtime its detail adds, keeping what the watchlist already
  /// gave. Seerr's watchlist names titles by TMDB id only, so its cards start
  /// with no name or poster.
  Future<AggregatedItem?> _withDetail(
    SeerrRepository repo,
    AggregatedItem card,
  ) async {
    final tmdbId = int.tryParse(card.id) ?? 0;
    if (tmdbId <= 0) return null;
    final raw = card.rawData;
    String? name;
    String? posterPath;
    String? backdropPath;
    String? overview;
    String? date;
    String? contentRating;
    int? runtimeMinutes;
    double? voteAverage;
    List<SeerrGenre> genres = const [];
    SeerrMediaInfo? mediaInfo;
    try {
      if (raw['SeerrMediaType'] == 'tv') {
        final d = await repo.getTvDetails(tmdbId);
        name = d.displayTitle;
        posterPath = d.posterPath;
        backdropPath = d.backdropPath;
        overview = d.overview;
        date = d.firstAirDate;
        contentRating = d.contentRating;
        voteAverage = d.voteAverage;
        genres = d.genres;
        mediaInfo = d.mediaInfo;
      } else {
        final d = await repo.getMovieDetails(tmdbId);
        name = d.title;
        posterPath = d.posterPath;
        backdropPath = d.backdropPath;
        overview = d.overview;
        date = d.releaseDate;
        contentRating = d.contentRating;
        voteAverage = d.voteAverage;
        runtimeMinutes = d.runtime;
        genres = d.genres;
        mediaInfo = d.mediaInfo;
      }
    } catch (_) {
      return null;
    }
    return AggregatedItem(
      id: card.id,
      serverId: card.serverId,
      rawData: {
        ...raw,
        // Fork: the detail's name is in the user's language, while the
        // watchlist keeps whatever title was stored when it was added (our
        // Letterboxd sync stores English, HTML-escaped titles).
        'Name': _text(name) ?? _text(raw['Name'] as String?) ?? '',
        'PosterPath': _text(raw['PosterPath'] as String?) ?? posterPath ?? '',
        'BackdropPath':
            _text(raw['BackdropPath'] as String?) ?? backdropPath ?? '',
        // Fork: same for the overview.
        'Overview': _text(overview) ?? _text(raw['Overview'] as String?) ?? '',
        if (genres.isNotEmpty)
          'Genres': [for (final g in genres.take(3)) g.name],
        'SeerrStatus': ?mediaInfo?.status,
        'JellyfinId': ?_text(mediaInfo?.jellyfinMediaId),
        'ProductionYear': ?(raw['ProductionYear'] ?? _year(_text(date))),
        'OfficialRating':
            ?(_text(raw['OfficialRating'] as String?) ?? _text(contentRating)),
        if (runtimeMinutes != null && runtimeMinutes > 0)
          'RunTimeTicks': runtimeMinutes * 60 * 10000000,
        if (raw['CommunityRating'] == null &&
            voteAverage != null &&
            voteAverage > 0)
          'CommunityRating': voteAverage,
      },
    );
  }

  static String _requestCardKey(AggregatedItem card) =>
      '${card.rawData['SeerrMediaType'] ?? ''}:${card.id}';

  static String _unescape(String value) => value
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  static String? _text(String? value) =>
      value == null || value.isEmpty ? null : value;

  static int? _year(String? date) => date != null && date.length >= 4
      ? int.tryParse(date.substring(0, 4))
      : null;

  /// Takes [item] off the Seerr watchlist and out of the Watchlist row.
  /// Returns where it sat, for [restoreToWatchlist], or null when Seerr
  /// refused, in which case the row is left as it was.
  Future<int?> removeFromWatchlist(AggregatedItem item) async {
    const type = FavoriteTypeFilter.watchlist;
    final row = _rowItems[type];
    final tmdbId = int.tryParse(item.id) ?? 0;
    if (row == null || item.serverId != 'seerr' || tmdbId <= 0) return null;
    final index = row.indexOf(item);
    if (index < 0) return null;
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.removeFromWatchlist(
        tmdbId: tmdbId,
        mediaType: item.rawData['SeerrMediaType'] as String? ?? 'movie',
      );
    } catch (_) {
      return null;
    }
    if (_disposed) return null;
    _rowItems[type] = [...row]..remove(item);
    final total = _rowTotalCounts[type];
    if (total != null && total > 0) _rowTotalCounts[type] = total - 1;
    notifyListeners();
    return index;
  }

  /// Puts back a title [removeFromWatchlist] took off, at [index].
  Future<void> restoreToWatchlist(AggregatedItem item, int index) async {
    const type = FavoriteTypeFilter.watchlist;
    final tmdbId = int.tryParse(item.id) ?? 0;
    if (tmdbId <= 0) return;
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      await repo.addToWatchlist(
        tmdbId: tmdbId,
        mediaType: item.rawData['SeerrMediaType'] as String? ?? 'movie',
      );
    } catch (_) {
      return;
    }
    if (_disposed) return;
    final row = [...?_rowItems[type]];
    row.insert(index.clamp(0, row.length), item);
    _rowItems[type] = row;
    final total = _rowTotalCounts[type];
    if (total != null) _rowTotalCounts[type] = total + 1;
    notifyListeners();
  }

  Future<void> loadMoreForType(FavoriteTypeFilter type) async {
    final items = _rowItems[type];
    if (items == null || items.isEmpty) return;
    final total = _rowTotalCounts[type] ?? 0;
    final fetched = _rowFetchedCounts[type] ?? items.length;
    if (fetched >= total) return;
    if (_inFlightPagingRowTypes.contains(type)) return;

    _inFlightPagingRowTypes.add(type);
    final generation = _loadGeneration;
    try {
      final currentOffset = fetched;
      final (newItems, totalCount) = await _fetchRowItems(
        type,
        startIndex: currentOffset,
      );
      // A reload while this page loaded has its own rows and counts.
      if (generation != _loadGeneration) return;
      _rowTotalCounts[type] = totalCount;

      if (newItems.isNotEmpty) {
        // The row as it is now, since filling in request cards can change it
        // while the page loads.
        _rowItems[type] = [...(_rowItems[type] ?? items), ...newItems];
        notifyListeners();
        if (type == FavoriteTypeFilter.watchlist) _enrichRequestCards();
      } else {
        _rowTotalCounts[type] = items.length;
      }
    } catch (_) {
    } finally {
      _inFlightPagingRowTypes.remove(type);
    }
  }

  Future<void> _fetchGridPage(int startIndex) async {
    final sortValue = _sortBy.apiValue;
    final sortOrder = _sortDirection == SortDirection.ascending
        ? 'Ascending'
        : 'Descending';
    final pageSize = startIndex == 0 ? 75 : 48;

    Map<String, dynamic> response;
    try {
      response = await _client.itemsApi.getItems(
        sortBy: sortValue,
        sortOrder: sortOrder,
        startIndex: startIndex,
        limit: pageSize,
        recursive: true,
        isFavorite: true,
        fields: _browseFields,
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode ?? 0;
      if (statusCode < 500) rethrow;
      final fallbackSort = sortValue.toLowerCase().contains('isfolder')
          ? 'SortName'
          : sortValue;
      response = await _client.itemsApi.getItems(
        sortBy: fallbackSort,
        sortOrder: sortOrder,
        startIndex: startIndex,
        limit: pageSize,
        recursive: true,
        isFavorite: true,
        fields: _browseFields,
        enableTotalRecordCount: false,
      );
    }

    final rawItems = (response['Items'] as List?) ?? [];
    final totalFromServer = response['TotalRecordCount'] as int?;
    if (totalFromServer != null) {
      _gridTotalCount = totalFromServer;
    } else {
      _gridTotalCount =
          startIndex + rawItems.length + (rawItems.length == pageSize ? 1 : 0);
    }

    final mapped = withoutBlockedItems(
      rawItems
          .cast<Map<String, dynamic>>()
          .map(
            (raw) => AggregatedItem(
              id: raw['Id']?.toString() ?? '',
              serverId: _client.baseUrl,
              rawData: raw,
            ),
          )
          .toList(),
    );

    _gridFetchedCount = startIndex + rawItems.length;

    if (startIndex == 0) {
      _gridItems = mapped;
    } else {
      _gridItems = [..._gridItems, ...mapped];
    }
  }

  Future<void> loadMoreGrid() async {
    if (_loadingMoreGrid || !hasMoreGrid) return;
    _loadingMoreGrid = true;
    notifyListeners();

    final prevFetched = _gridFetchedCount;
    try {
      await _fetchGridPage(_gridFetchedCount);
      if (_gridFetchedCount <= prevFetched) {
        _gridTotalCount = _gridFetchedCount;
      }
    } catch (_) {}

    _loadingMoreGrid = false;
    notifyListeners();
  }

  Future<void> setSortBy(LibrarySortBy value) async {
    if (_sortBy == value) return;
    _sortBy = value;
    await _prefs.set(UserPreferences.librarySortBy(_prefKey), value);
    await load();
  }

  Future<void> setSortDirection(SortDirection value) async {
    if (_sortDirection == value) return;
    _sortDirection = value;
    await _prefs.set(UserPreferences.librarySortDirection(_prefKey), value);
    await load();
  }

  Future<void> toggleSortDirection() => setSortDirection(
    _sortDirection == SortDirection.ascending
        ? SortDirection.descending
        : SortDirection.ascending,
  );

  Future<void> setImageType(ImageType value) async {
    if (_imageType == value) return;
    _imageType = value;
    await _prefs.set(UserPreferences.libraryImageType(_prefKey), value);
    notifyListeners();
  }

  Future<void> setPosterSize(PosterSize value) async {
    if (_posterSize == value) return;
    _posterSize = value;
    await _prefs.set(UserPreferences.favoritesPosterSize, value);
    notifyListeners();
  }
}
