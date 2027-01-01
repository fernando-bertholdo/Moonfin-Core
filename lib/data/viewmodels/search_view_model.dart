import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';
import 'package:server_plex/server_plex.dart'
    show plexItemToJellyfin, plexPersonToJellyfin;

import '../../l10n/current_app_localizations.dart';
import '../../preference/user_preferences.dart';
import '../../util/accent_folding.dart';
import '../../util/search_ranking.dart';
import '../../util/award_search.dart';
import '../../util/person_search.dart';
import '../../util/seerr_search_fallback.dart';
import '../../util/server_search.dart';
import '../models/aggregated_item.dart';
import '../repositories/multi_server_repository.dart';
import '../repositories/search_repository.dart';
import '../repositories/seerr_repository.dart';
import '../services/plugin_sync_service.dart';
import '../services/seerr/seerr_api_models.dart';
import '../utils/blocked_ratings.dart';
import '../utils/merged_copies.dart';

class SearchResultGroup {
  final String title;
  final List<String> itemTypes;
  final List<AggregatedItem> items;

  const SearchResultGroup({
    required this.title,
    required this.itemTypes,
    this.items = const [],
  });

  SearchResultGroup copyWith({List<AggregatedItem>? items}) =>
      SearchResultGroup(
        title: title,
        itemTypes: itemTypes,
        items: items ?? this.items,
      );
}

/// A single retro game that matched the query. Games live behind the Moonbase
/// plugin rather than the normal /Items search, so they carry their owning
/// [libraryId] (which [GameSummary] itself does not expose) for navigation.
class GameSearchResult {
  final String libraryId;
  final GameSummary game;

  const GameSearchResult({required this.libraryId, required this.game});
}

/// What Moonbase's natural-language search found: library items as item
/// cards, and titles the library lacks in Seerr's own search result shape.
class SmartSearchResults {
  final List<AggregatedItem> items;
  final List<SeerrDiscoverItem> seerr;

  const SmartSearchResults({this.items = const [], this.seerr = const []});

  static const empty = SmartSearchResults();

  bool get isEmpty => items.isEmpty && seerr.isEmpty;

  /// A server still building its first index answers with Ready false. On
  /// [plex] the items are Plex metadata and people are Role tags, so they go
  /// through the Plex client's own mappers and act like any other Plex item.
  factory SmartSearchResults.fromJson(
    Map<String, dynamic> json, {
    required String serverId,
    bool plex = false,
    bool includeSeerr = true,
  }) {
    if (json['Ready'] != true) return empty;
    final items = [
      for (final raw in (json['Items'] as List? ?? const []).whereType<Map>())
        if (!plex)
          raw.cast<String, dynamic>()
        else if (raw['type'] == 'person')
          plexPersonToJellyfin(raw)
        else
          plexItemToJellyfin(raw.cast<String, dynamic>()),
    ];
    return SmartSearchResults(
      items: withoutBlockedItems([
        for (final data in items)
          AggregatedItem(
            id: data['Id']?.toString() ?? '',
            serverId: serverId,
            rawData: data,
          ),
      ]),
      seerr: includeSeerr
          ? [
              for (final raw
                  in (json['Seerr'] as List? ?? const []).whereType<Map>())
                SeerrDiscoverItem.fromJson(raw.cast<String, dynamic>()),
            ].where((item) => !item.isBlacklisted).toList()
          : const [],
    );
  }
}

enum SearchState { idle, loading, ready, error }

class SearchViewModel extends ChangeNotifier {
  final SearchRepository _searchRepository;
  final MediaServerClient _client;
  final String? _scopedParentId;
  // Only set when search should cover every signed-in server.
  final MultiServerRepository? _multiServerRepository;
  final PluginSyncService? _pluginSync;
  SeerrRepository? _seerrRepository;

  SearchViewModel(
    this._searchRepository,
    this._client, {
    SeerrRepository? seerrRepository,
    String? scopedParentId,
    MultiServerRepository? multiServerRepository,
    PluginSyncService? pluginSync,
  }) : _seerrRepository = seerrRepository,
       _multiServerRepository = multiServerRepository,
       _pluginSync = pluginSync,
       _scopedParentId = (scopedParentId != null && scopedParentId.isNotEmpty)
           ? scopedParentId
           : null;

  void setSeerrRepository(SeerrRepository repo) {
    _seerrRepository = repo;
  }

  ImageApi imageApiFor(AggregatedItem item) =>
      _multiServerRepository?.getImageApiForServer(item.serverId) ??
      _client.imageApi;

  Map<String, String> _serverNames = const {};

  /// The server [item] came from, or null when only one server was searched.
  String? serverNameFor(AggregatedItem item) => _serverNames[item.serverId];

  SearchState _state = SearchState.idle;
  SearchState get state => _state;

  String _query = '';
  String get query => _query;

  List<SearchResultGroup> _results = const [];
  List<SearchResultGroup> get results => _results;

  List<SeerrDiscoverItem> _seerrResults = const [];
  List<SeerrDiscoverItem> get seerrResults => _seerrResults;

  /// The person the query names ("wes and" -> Wes Anderson) and their titles,
  /// which the title searches would not find. Null when the query names no one.
  PersonFilmography? _person;
  PersonFilmography? get person => _person;

  /// The award collection the query names ("oscar melhor" -> Oscar · Melhor
  /// Filme) and its titles. Null when the query asks for no award.
  ({AggregatedItem collection, List<AggregatedItem> titles})? _award;
  ({AggregatedItem collection, List<AggregatedItem> titles})? get award =>
      _award;

  /// The rows the server built for the query (a person, an Oscar category,
  /// a genre and a period). When the server answers, its reading replaces the
  /// app's own person and award lookups.
  List<ServerSearchRow> _serverRows = const [];
  List<ServerSearchRow> get serverRows => _serverRows;
  // The query the server answered, even with no rows.
  String _serverQuery = '';

  /// The library titles of the person the server found, which the library
  /// search by name would not bring, for the Movies and Series tabs.
  List<AggregatedItem> get personLibraryItems => [
    for (final r in _serverRows)
      if (r.kind == 'person') ...r.libraryItems,
  ];

  List<GameSearchResult> _gameResults = const [];
  List<GameSearchResult> get gameResults => _gameResults;

  SmartSearchResults _smartResults = SmartSearchResults.empty;
  SmartSearchResults get smartResults => _smartResults;
  // The query [_smartResults] answered, so searching it again (on submit after
  // the debounce already ran) keeps the rows up until the new answer lands.
  String _smartQuery = '';

  // All games across every game library, fetched once per session and filtered
  // client-side since the plugin exposes no search endpoint.
  Future<List<GameSearchResult>>? _allGamesFuture;

  Object? _error;
  Object? get error => _error;

  Timer? _debounceTimer;

  static const _debounceMs = 600;
  static const _resultLimit = 24;
  static const _globalFetchLimit = 240;
  // Some servers answer a people search far slower than everything else, so
  // the rest of the results only wait a moment for it and it's dropped if it
  // takes too long.
  static const _peopleGrace = Duration(seconds: 1);
  static const _peopleTimeout = Duration(seconds: 10);
  static const _smartTimeout = Duration(seconds: 10);

  // Counts searches, so people that answer late only fill in their own search.
  int _searchRun = 0;

  static List<SearchResultGroup> _bookSearchGroups() {
    final l10n = currentAppLocalizations();
    return [
      SearchResultGroup(title: l10n.books, itemTypes: const ['Book']),
      SearchResultGroup(title: l10n.audiobooks, itemTypes: const ['AudioBook']),
    ];
  }

  static List<SearchResultGroup> _searchGroups() {
    final l10n = currentAppLocalizations();
    return [
      SearchResultGroup(title: l10n.books, itemTypes: const ['Book']),
      SearchResultGroup(title: l10n.audiobooks, itemTypes: const ['AudioBook']),
      SearchResultGroup(title: l10n.movies, itemTypes: const ['Movie']),
      SearchResultGroup(title: l10n.series, itemTypes: const ['Series']),
      SearchResultGroup(title: l10n.seasons, itemTypes: const ['Season']),
      SearchResultGroup(title: l10n.episodes, itemTypes: const ['Episode']),
      SearchResultGroup(title: l10n.videos, itemTypes: const ['Video']),
      SearchResultGroup(
        title: l10n.musicVideos,
        itemTypes: const ['MusicVideo'],
      ),
      SearchResultGroup(title: l10n.trailers, itemTypes: const ['Trailer']),
      SearchResultGroup(title: l10n.programs, itemTypes: const ['Program']),
      SearchResultGroup(
        title: l10n.channels,
        itemTypes: const ['LiveTvChannel', 'TvChannel'],
      ),
      SearchResultGroup(title: l10n.playlists, itemTypes: const ['Playlist']),
      SearchResultGroup(
        title: l10n.artists,
        itemTypes: const ['MusicArtist', 'AlbumArtist'],
      ),
      SearchResultGroup(title: l10n.albums, itemTypes: const ['MusicAlbum']),
      SearchResultGroup(title: l10n.songs, itemTypes: const ['Audio']),
      SearchResultGroup(
        title: l10n.photoAlbums,
        itemTypes: const ['PhotoAlbum'],
      ),
      SearchResultGroup(title: l10n.photos, itemTypes: const ['Photo']),
      SearchResultGroup(title: l10n.collections, itemTypes: const ['BoxSet']),
      SearchResultGroup(title: l10n.people, itemTypes: const ['Person']),
      SearchResultGroup(
        title: l10n.folders,
        itemTypes: const ['Folder', 'CollectionFolder', 'UserView'],
      ),
    ];
  }

  void searchDebounced(String query) {
    final trimmed = query.trim();
    if (trimmed == _query) return;
    _query = trimmed;

    _debounceTimer?.cancel();

    if (trimmed.isEmpty) {
      _results = const [];
      _seerrResults = const [];
      _person = null;
      _award = null;
      _serverRows = const [];
      _serverQuery = '';
      _gameResults = const [];
      _smartResults = SmartSearchResults.empty;
      _smartQuery = '';
      _state = SearchState.idle;
      notifyListeners();
      return;
    }

    _state = SearchState.loading;
    notifyListeners();

    _debounceTimer = Timer(
      const Duration(milliseconds: _debounceMs),
      () => _executeSearch(trimmed),
    );
  }

  void searchImmediate(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _query = trimmed;
    _debounceTimer?.cancel();
    _state = SearchState.loading;
    notifyListeners();
    _executeSearch(trimmed);
  }

  Future<void> _executeSearch(String query) async {
    if (query != _query) return;
    final run = ++_searchRun;
    // A year or a kind in the query ("oldboy 2003", "série batman") orders
    // the results rather than being searched as more words.
    final intent = query.toLowerCase().startsWith('studio:')
        ? SearchIntent(query)
        : SearchIntent.parse(query);
    final searchText = intent.text;

    try {
      final activeGroups = _scopedParentId != null
          ? _bookSearchGroups()
          : _searchGroups();
      final seerrFuture = _fetchSeerrResults(searchText);
      final smartFuture = _fetchSmartResults(query);
      final understandFuture = _fetchServerRows(query);
      final gamesFuture = _scopedParentId != null
          ? Future.value(const <GameSearchResult>[])
          : _fetchGameResults(query);

      final (groups, peopleFuture) = _scopedParentId != null
          ? (
              await Future.wait(
                activeGroups.map((group) async {
                  final items = await _searchRepository.search(
                    searchText,
                    includeItemTypes: group.itemTypes,
                    parentId: _scopedParentId,
                    limit: _resultLimit,
                  );
                  return group.copyWith(items: items);
                }),
              ),
              Future.value(const <AggregatedItem>[]),
            )
          : await _buildGroupedGlobalResults(searchText, activeGroups);
      final seerrAnswer = await seerrFuture;
      final seerr = rankRequestResults(seerrAnswer, intent);
      final games = await gamesFuture;

      // With nothing else to show, the results wait for smart search and
      // people instead of coming up empty.
      final hasLibraryResults =
          groups.any((g) => g.items.isNotEmpty) ||
          seerr.isNotEmpty ||
          games.isNotEmpty;
      final smart = hasLibraryResults ? null : await smartFuture;
      final hasOtherResults = hasLibraryResults || !(smart?.isEmpty ?? true);
      final people = hasOtherResults
          ? await peopleFuture
                .then<List<AggregatedItem>?>((found) => found)
                .timeout(_peopleGrace, onTimeout: () => null)
          : await peopleFuture;

      if (run != _searchRun || query != _query) return;

      _results = _withPeople(
        rankLibraryGroups(groups, intent),
        people ?? const [],
      );
      _seerrResults = seerr;
      if (_serverQuery != query) _serverRows = const [];
      unawaited(_applyServerRows(understandFuture, run, query));
      // Once the server has read this query, its rows stand for these.
      if (_serverQuery != query) {
        final named = namedPerson(searchText, seerrAnswer);
        if (named?.id != _person?.id) _person = null;
        if (named != null && _person == null) {
          unawaited(_loadPerson(named, run, query));
        }
        final collections = [
          for (final g in _results)
            if (g.itemTypes.contains('BoxSet')) ...g.items,
        ];
        final awardIndex = awardCollectionIndex(query, [
          for (final c in collections) c.name,
        ]);
        final awardPick = awardIndex == null ? null : collections[awardIndex];
        if (awardPick?.id != _award?.collection.id) _award = null;
        if (awardPick != null && _award == null) {
          unawaited(_loadAward(awardPick, run, query));
        }
      }
      _gameResults = games;
      if (smart != null || _smartQuery != query) {
        _smartResults = smart ?? SmartSearchResults.empty;
        _smartQuery = query;
      }
      _state = SearchState.ready;
      if (smart == null) {
        unawaited(
          smartFuture.then((found) {
            if (found.isEmpty || run != _searchRun || query != _query) return;
            _smartResults = found;
            notifyListeners();
          }),
        );
      }
      if (people == null) {
        unawaited(
          peopleFuture.then((found) {
            if (found.isEmpty || run != _searchRun || query != _query) return;
            _results = _withPeople(rankLibraryGroups(groups, intent), found);
            notifyListeners();
          }),
        );
      }
    } catch (e) {
      if (run != _searchRun || query != _query) return;
      _error = e;
      _state = SearchState.error;
    }
    notifyListeners();
  }

  /// Every group in order with the People group left empty, and the people
  /// search that fills it.
  Future<(List<SearchResultGroup>, Future<List<AggregatedItem>>)>
  _buildGroupedGlobalResults(
    String query,
    List<SearchResultGroup> activeGroups,
  ) async {
    // Looked up once before the searches start, so each of them reuses it
    // instead of looking the servers up again.
    final sessions = await _multiServerRepository?.getLoggedInServers();
    _serverNames = sessions != null && sessions.length > 1
        ? {
            for (final session in sessions)
              session.server.id: session.server.name,
          }
        : const {};
    final peopleFuture = _searchEachServer(
      (repository) => repository
          .searchPeople(query, limit: _resultLimit)
          .timeout(_peopleTimeout),
      label: 'people search',
    ).then(_interleave).catchError((_) => <AggregatedItem>[]);
    final channelsFuture = _channelMatches(query);
    final perServerItems = await _searchEachServer(
      (repository) => repository.searchGroups(
        query,
        [
          for (final group in activeGroups)
            if (!group.itemTypes.contains('Person') &&
                !group.itemTypes.contains('LiveTvChannel'))
              group.itemTypes,
        ],
        perGroup: _resultLimit,
        limit: _globalFetchLimit,
      ),
      label: 'search',
    );
    final channels = await channelsFuture;
    final foldsCopies =
        _serverNames.isNotEmpty &&
        GetIt.instance.isRegistered<UserPreferences>() &&
        GetIt.instance<UserPreferences>().effectiveMergeLibrariesByType;

    final grouped = <SearchResultGroup>[];
    for (final group in activeGroups) {
      if (group.itemTypes.contains('Person')) {
        grouped.add(group);
        continue;
      }
      if (group.itemTypes.contains('LiveTvChannel')) {
        grouped.add(group.copyWith(items: channels));
        continue;
      }
      final matched = _interleave([
        for (final items in perServerItems)
          items.where((item) => group.itemTypes.contains(item.type)).toList(),
      ]);
      // With merged libraries a title several servers hold is one result.
      final shown = foldsCopies ? foldCopies(matched) : matched;
      grouped.add(group.copyWith(items: shown.take(_resultLimit).toList()));
    }

    return (grouped, peopleFuture);
  }

  /// The groups that have something to show, with [people] in the People
  /// group.
  static List<SearchResultGroup> _withPeople(
    List<SearchResultGroup> groups,
    List<AggregatedItem> people,
  ) => [
    for (final group in groups)
      if (group.itemTypes.contains('Person'))
        group.copyWith(items: people.take(_resultLimit).toList())
      else
        group,
  ].where((g) => g.items.isNotEmpty).toList();

  Future<List<List<AggregatedItem>>> _searchEachServer(
    Future<List<AggregatedItem>> Function(SearchRepository repository) search, {
    required String label,
  }) async {
    final multiServer = _multiServerRepository;
    if (multiServer == null) return [await search(_searchRepository)];
    return multiServer.searchEachServer(search, label: label);
  }

  /// Takes one result from each server in turn, so every server keeps its own
  /// ranking and none crowds the others out of a capped group.
  static List<AggregatedItem> _interleave(
    List<List<AggregatedItem>> perServer,
  ) {
    final longest = perServer.fold(0, (most, items) => max(most, items.length));
    return [
      for (var i = 0; i < longest; i++)
        for (final items in perServer)
          if (i < items.length) items[i],
    ];
  }

  // The lineup is fetched once per search session and reused across queries,
  // since /LiveTv/Channels has no search parameter of its own.
  Future<List<AggregatedItem>>? _channelsFuture;

  Future<List<AggregatedItem>> _channelMatches(String query) async {
    // Channels come back wholesale rather than through a search the server
    // answers, so the folding it would have done has to happen here.
    final q = foldForSearch(query.trim());
    if (q.isEmpty || q.startsWith('studio:')) return const [];
    _channelsFuture ??= _searchEachServer(
      (repository) => repository.fetchLiveTvChannels(),
      label: 'channel lineup',
    ).then((perServer) => perServer.expand((channels) => channels).toList());
    try {
      final all = await _channelsFuture!;
      return all
          .where((c) => foldForSearch(c.name).contains(q))
          .take(_resultLimit)
          .toList();
    } catch (_) {
      // A server without Live TV shouldn't break search. Retry next query in
      // case the failure was transient.
      _channelsFuture = null;
      return const [];
    }
  }

  Future<List<SeerrDiscoverItem>> _fetchSeerrResults(String query) async {
    if (_scopedParentId != null) return const [];
    if (query.trim().toLowerCase().startsWith('studio:')) return const [];
    final repo = _seerrRepository;
    if (repo == null) return const [];
    try {
      await repo.ensureInitialized();
      if (!repo.isAvailable) return const [];
      if (query.trim().length < repo.minSearchQueryLength) return const [];
      // TMDB finds nothing for a slip or a missing word, so an empty answer is
      // retried with looser queries.
      return await searchTolerant<SeerrDiscoverItem>(
        query,
        (q) async => (await repo.search(q, limit: _resultLimit)).results
            .where((item) => item.mediaType != 'person' || q == query)
            .where((item) => !item.isBlacklisted)
            .toList(),
        (item) => [
          item.title,
          item.name,
          item.originalTitle,
          item.originalName,
        ],
        keyOf: (item) => '${item.mediaType}:${item.id}',
      );
    } catch (_) {
      return const [];
    }
  }

  Future<void> _loadAward(
    AggregatedItem collection,
    int run,
    String query,
  ) async {
    try {
      final titles = await _searchRepository.collectionItems(collection.id);
      if (run != _searchRun || query != _query || titles.isEmpty) return;
      if (_serverQuery == query) return;
      _award = (collection: collection, titles: titles);
      notifyListeners();
    } catch (_) {
      // The collection still shows in its own row.
    }
  }

  Future<void> _loadPerson(
    SeerrDiscoverItem person,
    int run,
    String query,
  ) async {
    final repo = _seerrRepository;
    if (repo == null) return;
    try {
      final credits = await repo.getPersonCombinedCredits(person.id);
      if (run != _searchRun || query != _query) return;
      if (_serverQuery == query) return;
      final titles = filmographyFor(credits)
          .where((item) => !item.isBlacklisted)
          .toList();
      if (titles.isEmpty) return;
      _person = (
        id: person.id,
        name: person.name ?? '',
        role: roleFromCredits(credits),
        titles: titles,
      );
      notifyListeners();
    } catch (_) {
      // Without the credits the search shows what it found by name.
    }
  }

  /// Names the server offers while [typed] is being typed (library titles
  /// and people first, then titles to request), or null when the server has
  /// no such list, so the caller can fall back to its own.
  Future<List<String>?> serverSuggestions(String typed, {int limit = 6}) async {
    final pluginSync = _pluginSync;
    if (pluginSync == null || _scopedParentId != null) return null;
    if (_client.serverType == ServerType.plex) return null;
    final text = typed.trim();
    if (text.length < 2) return const [];
    try {
      final found = await pluginSync
          .fetchSearchSuggest(_client, text, limit: limit)
          .timeout(const Duration(seconds: 3));
      if (found == null) return null;
      final seerr = _seerrRepository?.isAvailable ?? false;
      final seen = <String>{};
      return [
        for (final s in found)
          if ((s['InLibrary'] == true || seerr) &&
              (s['Text']?.toString() ?? '').isNotEmpty &&
              seen.add(foldForSearch(s['Text'].toString())))
            s['Text'].toString(),
      ];
    } catch (_) {
      return null;
    }
  }

  /// The server's reading of [query], or null when it has none to give
  /// (no Moonbase, an older one, a library search or a timeout).
  Future<List<ServerSearchRow>?> _fetchServerRows(String query) async {
    final pluginSync = _pluginSync;
    if (pluginSync == null || _scopedParentId != null) return null;
    if (query.toLowerCase().startsWith('studio:')) return null;
    if (_client.serverType == ServerType.plex) return null;
    try {
      final data = await pluginSync
          .fetchSearchUnderstand(
            _client,
            query,
            language: currentAppLocalizations().localeName,
          )
          .timeout(_smartTimeout);
      if (data == null || data['Rows'] is! List) return null;
      return parseServerSearchRows(
        data,
        serverId: _client.baseUrl,
        includeSeerr: _seerrRepository?.isAvailable ?? false,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _applyServerRows(
    Future<List<ServerSearchRow>?> rows,
    int run,
    String query,
  ) async {
    final found = await rows;
    if (found == null || run != _searchRun || query != _query) return;
    _serverQuery = query;
    _serverRows = found;
    // The server's reading wins over the app's own guesses.
    _award = null;
    final p = found.where((r) => r.kind == 'person').firstOrNull;
    _person = p?.person == null
        ? null
        : (
            id: p!.person!.id,
            name: p.person!.name,
            role: p.person!.role,
            titles: p.requestable,
          );
    notifyListeners();
  }

  Future<SmartSearchResults> _fetchSmartResults(String query) async {
    final pluginSync = _pluginSync;
    if (pluginSync == null || !pluginSync.smartSearchEnabled) {
      return SmartSearchResults.empty;
    }
    if (_scopedParentId != null || query.toLowerCase().startsWith('studio:')) {
      return SmartSearchResults.empty;
    }
    // A single word is a title or a name, which the normal search handles.
    if (query.split(RegExp(r'\s+')).length < 2) return SmartSearchResults.empty;
    try {
      final data = await pluginSync
          .fetchSmartSearch(_client, query)
          .timeout(_smartTimeout);
      if (data == null) return SmartSearchResults.empty;
      return SmartSearchResults.fromJson(
        data,
        serverId: _client.baseUrl,
        plex: _client.serverType == ServerType.plex,
        includeSeerr: _seerrRepository?.isAvailable ?? false,
      );
    } catch (_) {
      return SmartSearchResults.empty;
    }
  }

  Future<List<GameSearchResult>> _fetchGameResults(String query) async {
    // Games have no search endpoint, so the whole set is matched here and the
    // folding is this side's to do.
    final q = foldForSearch(query.trim());
    if (q.isEmpty || q.startsWith('studio:')) return const [];
    final gamesApi = _client.gamesApi;
    if (gamesApi == null) return const [];
    try {
      _allGamesFuture ??= _fetchAllGames(gamesApi);
      final all = await _allGamesFuture!;
      return all
          .where(
            (r) =>
                foldForSearch(r.game.title).contains(q) ||
                foldForSearch(r.game.fileName).contains(q),
          )
          .take(_resultLimit)
          .toList();
    } catch (_) {
      _allGamesFuture = null;
      return const [];
    }
  }

  Future<List<GameSearchResult>> _fetchAllGames(GamesApi gamesApi) async {
    final libraries = await gamesApi.getLibraries();
    final perLibrary = await Future.wait(
      libraries.map((library) async {
        final games = await gamesApi.getGames(library.id);
        return games.map(
          (game) => GameSearchResult(libraryId: library.id, game: game),
        );
      }),
    );
    return perLibrary.expand((results) => results).toList();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    // Keeps searches that answer after the screen closed from landing on it.
    _searchRun++;
    super.dispose();
  }
}

/// Request results by title, then the query's hints, then votes, so the
/// original Oldboy comes before the remake and the 2022 Batman before the
/// 1966 series.
List<SeerrDiscoverItem> rankRequestResults(
  List<SeerrDiscoverItem> items,
  SearchIntent intent,
) => rankBy(
  items,
  (item) => requestScore(
    titles: [item.title ?? item.name, item.originalTitle, item.originalName],
    mediaType: item.mediaType,
    date: item.releaseDate ?? item.firstAirDate,
    voteCount: item.voteCount,
    genreIds: item.genreIds,
    originalLanguage: item.originalLanguage,
    intent: intent,
  ),
);

/// Library rows keep the server's order inside each title tier, with the
/// titles that match the query ahead of the ones found through the overview.
List<SearchResultGroup> rankLibraryGroups(
  List<SearchResultGroup> groups,
  SearchIntent intent,
) => [
  for (final group in groups)
    group.copyWith(
      items: rankBy(group.items, (item) {
        var score =
            bestTitleTier([
              item.name,
              item.rawData['OriginalTitle'] as String?,
              item.sortName,
            ], intent.text) *
            10.0;
        if (intent.year != null && item.productionYear == intent.year) {
          score += 15;
        }
        return score;
      }),
    ),
];
