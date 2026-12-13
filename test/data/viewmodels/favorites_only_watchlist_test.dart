import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/utils/blocked_ratings.dart';
import 'package:moonfin/data/viewmodels/favorites_view_model.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _ItemsApi extends Mock implements ItemsApi {}

class _MdbList extends Mock implements MdbListRepository {}

class _Seerr extends Mock implements SeerrRepository {}

// The navbar's Watchlist button opens the favorites screen narrowed to the
// Watchlist, which must skip the server's favorites entirely.
void main() {
  late UserPreferences prefs;
  late _ItemsApi api;
  late _Client client;
  late _Seerr seerr;

  setUp(() async {
    await GetIt.instance.reset();
    resetParentalFilterCache();
    FavoritesViewModel.clearFilledCards();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    GetIt.instance.registerSingleton<UserPreferences>(prefs);

    api = _ItemsApi();
    when(
      () => api.getItems(
        sortBy: any(named: 'sortBy'),
        sortOrder: any(named: 'sortOrder'),
        startIndex: any(named: 'startIndex'),
        limit: any(named: 'limit'),
        recursive: any(named: 'recursive'),
        isFavorite: any(named: 'isFavorite'),
        includeItemTypes: any(named: 'includeItemTypes'),
        fields: any(named: 'fields'),
      ),
    ).thenAnswer(
      (_) async => {
        'Items': [
          {'Id': 'fav', 'Type': 'Movie', 'Name': 'Favorite'},
        ],
        'TotalRecordCount': 1,
      },
    );
    client = _Client();
    when(() => client.itemsApi).thenReturn(api);
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    when(() => client.baseUrl).thenReturn('https://jellyfin.test');

    seerr = _Seerr();
    when(() => seerr.ensureInitialized()).thenAnswer((_) async {});
    when(() => seerr.isAvailable).thenReturn(true);
    when(() => seerr.getMovieDetails(any())).thenThrow(Exception('offline'));
    when(() => seerr.getWatchlist(page: any(named: 'page'))).thenAnswer(
      (inv) async {
        final page = inv.namedArguments[#page] as int;
        // Fork: the narrowed screen reads every page; the full screen only
        // the first.
        return SeerrDiscoverPage(
          results: [
            page == 1
                ? const SeerrDiscoverItem(
                    id: 7,
                    mediaType: 'movie',
                    title: 'Seven',
                  )
                : SeerrDiscoverItem(
                    id: 100 + page,
                    mediaType: 'movie',
                    title: 'Page $page',
                  ),
          ],
          totalPages: 6,
          totalResults: 120,
          page: page,
        );
      },
    );
    GetIt.instance.registerLazySingletonAsync<SeerrRepository>(
      () async => seerr,
    );
  });

  tearDown(() async => GetIt.instance.reset());

  FavoritesViewModel build({FavoriteTypeFilter? only}) => FavoritesViewModel(
    client: client,
    prefs: prefs,
    mdbListRepository: _MdbList(),
    only: only,
  );

  test('only the watchlist loads when the screen is narrowed to it', () async {
    final vm = build(only: FavoriteTypeFilter.watchlist);
    addTearDown(vm.dispose);

    await vm.load();

    expect(vm.types, [FavoriteTypeFilter.watchlist]);
    expect(vm.rowItems.keys, [FavoriteTypeFilter.watchlist]);
    // Fork: every page, newest first (Seerr's order turned around when the
    // homelab gives no order).
    expect(
      [for (final c in vm.rowItems[FavoriteTypeFilter.watchlist]!) c.id],
      ['106', '105', '104', '103', '102', '7'],
    );
    // The header counts the whole watchlist, not just the first page.
    expect(vm.totalCount, 120);
    verifyNever(
      () => api.getItems(
        sortBy: any(named: 'sortBy'),
        sortOrder: any(named: 'sortOrder'),
        startIndex: any(named: 'startIndex'),
        limit: any(named: 'limit'),
        recursive: any(named: 'recursive'),
        isFavorite: any(named: 'isFavorite'),
        includeItemTypes: any(named: 'includeItemTypes'),
        fields: any(named: 'fields'),
      ),
    );
  });

  test(
    'the watchlist keeps its tab even when favorites use the grid',
    () async {
      await prefs.set(
        UserPreferences.favoritesViewStyle,
        FavoritesViewStyle.library,
      );
      final vm = build(only: FavoriteTypeFilter.watchlist);
      addTearDown(vm.dispose);

      expect(vm.viewStyle, FavoritesViewStyle.home);
    },
  );

  test('the full screen still loads every kind', () async {
    final vm = build();
    addTearDown(vm.dispose);

    await vm.load();

    expect(vm.types, FavoritesViewModel.rowTypes);
    expect(vm.rowItems[FavoriteTypeFilter.movie]!.single.id, 'fav');
    expect(vm.rowItems[FavoriteTypeFilter.watchlist]!.single.id, '7');
  });

  test('a card filled in once opens filled in the next time', () async {
    when(() => seerr.getMovieDetails(7)).thenAnswer(
      (_) async => const SeerrMovieDetails(
        id: 7,
        title: 'Seven',
        posterPath: '/seven.jpg',
      ),
    );
    final first = build(only: FavoriteTypeFilter.watchlist);
    await first.load();
    await pumpEventQueue();
    first.dispose();

    final second = build(only: FavoriteTypeFilter.watchlist);
    addTearDown(second.dispose);
    await second.load();

    final card = second.rowItems[FavoriteTypeFilter.watchlist]!.last;
    expect(card.rawData['PosterPath'], '/seven.jpg');
    verify(() => seerr.getMovieDetails(7)).called(1);
  });

  test('a filled card carries what the spotlight shows', () async {
    when(() => seerr.getMovieDetails(7)).thenAnswer(
      (_) async => const SeerrMovieDetails(
        id: 7,
        title: 'Seven',
        overview: 'Localized overview',
        genres: [SeerrGenre(id: 1, name: 'Drama')],
        mediaInfo: SeerrMediaInfo(status: 5, jellyfinMediaId: 'jf7'),
      ),
    );
    final vm = build(only: FavoriteTypeFilter.watchlist);
    addTearDown(vm.dispose);
    await vm.load();
    await pumpEventQueue();

    final card = vm.rowItems[FavoriteTypeFilter.watchlist]!.last;
    expect(card.overview, 'Localized overview');
    expect(card.genres, ['Drama']);
    expect(card.rawData['SeerrStatus'], 5);
    expect(card.rawData['JellyfinId'], 'jf7');
  });

  test('removing a title takes it off Seerr and out of the row', () async {
    when(
      () => seerr.removeFromWatchlist(
        tmdbId: any(named: 'tmdbId'),
        mediaType: any(named: 'mediaType'),
      ),
    ).thenAnswer((_) async {});
    when(
      () => seerr.addToWatchlist(
        tmdbId: any(named: 'tmdbId'),
        mediaType: any(named: 'mediaType'),
      ),
    ).thenAnswer((_) async {});
    final vm = build(only: FavoriteTypeFilter.watchlist);
    addTearDown(vm.dispose);
    await vm.load();
    final card = vm.rowItems[FavoriteTypeFilter.watchlist]!.last;

    final index = await vm.removeFromWatchlist(card);

    expect(index, 5);
    expect(vm.rowItems[FavoriteTypeFilter.watchlist], hasLength(5));
    expect(vm.totalCount, 119);
    verify(() => seerr.removeFromWatchlist(tmdbId: 7, mediaType: 'movie'))
        .called(1);

    await vm.restoreToWatchlist(card, index!);

    expect(vm.rowItems[FavoriteTypeFilter.watchlist]!.last.id, '7');
    expect(vm.totalCount, 120);
  });

  test('a refused removal leaves the row alone', () async {
    when(
      () => seerr.removeFromWatchlist(
        tmdbId: any(named: 'tmdbId'),
        mediaType: any(named: 'mediaType'),
      ),
    ).thenThrow(Exception('403'));
    final vm = build(only: FavoriteTypeFilter.watchlist);
    addTearDown(vm.dispose);
    await vm.load();
    final card = vm.rowItems[FavoriteTypeFilter.watchlist]!.last;

    expect(await vm.removeFromWatchlist(card), isNull);
    expect(vm.rowItems[FavoriteTypeFilter.watchlist], hasLength(6));
    expect(vm.rowItems[FavoriteTypeFilter.watchlist]!.last.id, '7');
  });
}
