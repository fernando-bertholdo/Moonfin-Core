import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/server_messages_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/search/search_screen.dart';
import 'package:moonfin/ui/widgets/navigation_layout.dart';
import 'package:moonfin/util/game_library.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The search screen renders inside the navigation chrome, so the whole
// chrome's dependency set has to be standing.
class _FakeUserRepository extends Fake implements UserRepository {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> get currentUserStream => const Stream.empty();
}

class _FakeUserViewsRepository extends ChangeNotifier
    implements UserViewsRepository {
  @override
  Future<List<AggregatedLibrary>> getUserViews() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginSyncService extends ChangeNotifier
    implements PluginSyncService {
  Map<String, dynamic>? smartAnswer;

  @override
  bool get seerrAvailable => false;

  @override
  bool get calendarAvailable => false;

  @override
  bool get smartSearchEnabled => smartAnswer != null;

  @override
  Future<Map<String, dynamic>?> fetchSmartSearch(
    MediaServerClient client,
    String query, {
    int limit = 20,
  }) async => smartAnswer;

  Map<String, dynamic>? understandAnswer;
  List<Map<String, dynamic>>? suggestAnswer;
  final suggestAsked = <String>[];

  @override
  Future<Map<String, dynamic>?> fetchSearchUnderstand(
    MediaServerClient client,
    String query, {
    String? language,
  }) async => understandAnswer;

  @override
  Future<List<Map<String, dynamic>>?> fetchSearchSuggest(
    MediaServerClient client,
    String query, {
    int limit = 8,
  }) async {
    suggestAsked.add(query);
    return suggestAnswer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSeerrRepository extends Fake implements SeerrRepository {
  _FakeSeerrRepository([this.results = const [], this.credits]);

  final List<SeerrDiscoverItem> results;
  final SeerrPersonCombinedCredits? credits;

  @override
  Future<SeerrPersonCombinedCredits> getPersonCombinedCredits(
    int personId,
  ) async => credits ?? const SeerrPersonCombinedCredits();

  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  bool get isAvailable => true;

  @override
  int get minSearchQueryLength => 1;

  @override
  Future<SeerrDiscoverPage> search(
    String query, {
    String? mediaType,
    int limit = 20,
    int offset = 0,
  }) async => SeerrDiscoverPage(results: results);
}

class _FakeSessionRepository extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

class _FakeGameLibraryRegistry extends Fake implements GameLibraryRegistry {
  @override
  Future<void> refresh() async {}
}

class _FakePlaybackManager extends Fake implements PlaybackManager {
  @override
  final PlayerState state = PlayerState();

  @override
  final QueueService queueService = QueueService();
}

class _FakeClientFactory extends Fake implements MediaServerClientFactory {}

class _FakeServerMessages extends ChangeNotifier
    implements ServerMessagesService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockClient extends Mock implements MediaServerClient {}

class _MockImageApi extends Mock implements ImageApi {}

/// Finds a movie and a folder straight away and holds the people search until
/// the test lets it answer.
class _FakeItemsApi extends Fake implements ItemsApi {
  // Made on the first search so it completes inside the test's fake clock.
  Completer<Map<String, dynamic>>? people;

  // Extra items every search finds, such as a collection.
  List<Map<String, dynamic>> extra = const [];

  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) => (people ??= Completer()).future;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.namedArguments[#parentId] == 'oscar1') {
      return Future.value(const {
        'Items': [
          {'Id': 'w1', 'Name': 'Winner Film', 'Type': 'Movie'},
        ],
      });
    }
    return Future.value({
      'Items': [
        {'Id': 'm1', 'Name': 'Movie One', 'Type': 'Movie'},
        {'Id': 'f1', 'Name': 'Folder One', 'Type': 'Folder'},
        ...extra,
      ],
    });
  }
}

void main() {
  late _FakeItemsApi itemsApi;
  late _FakePluginSyncService pluginSync;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    itemsApi = _FakeItemsApi();
    pluginSync = _FakePluginSyncService();

    final client = _MockClient();
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.imageApi).thenReturn(_MockImageApi());
    when(() => client.gamesApi).thenReturn(null);
    when(() => client.baseUrl).thenReturn('http://jf');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);

    final getIt = GetIt.instance;
    getIt.registerSingleton<PreferenceStore>(store);
    getIt.registerSingleton<UserPreferences>(UserPreferences(store));
    getIt.registerSingleton<UserRepository>(_FakeUserRepository());
    getIt.registerSingleton<UserViewsRepository>(_FakeUserViewsRepository());
    getIt.registerSingleton<PluginSyncService>(pluginSync);
    getIt.registerSingleton<SeerrPreferences>(
      SeerrPreferences(store, _FakeSessionRepository()),
    );
    getIt.registerSingleton<GameLibraryRegistry>(_FakeGameLibraryRegistry());
    getIt.registerSingleton<PlaybackManager>(_FakePlaybackManager());
    getIt.registerSingleton<MediaServerClientFactory>(_FakeClientFactory());
    getIt.registerSingleton<ServerMessagesService>(_FakeServerMessages());
    getIt.registerSingleton<MediaServerClient>(client);
    getIt.registerSingleton<SearchRepository>(SearchRepository(client));
    getIt.registerSingleton<RecentSearchesStore>(RecentSearchesStore(store));
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    NavigationLayout.chromeFocusRoots.clear();
    await GetIt.instance.reset();
  });

  Future<void> searchWithPeoplePending(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one'),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Future<void> peopleAnswer(WidgetTester tester) async {
    itemsApi.people!.complete({
      'Items': [
        {'Id': 'p1', 'Name': 'Person One'},
      ],
    });
    await tester.pumpAndSettle();
  }

  testWidgets('results show while people are still searching', (tester) async {
    await searchWithPeoplePending(tester);

    expect(find.text('Movie One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
  });

  testWidgets('people arriving late keep the picked tab selected', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    await tester.tap(find.text('Folders: 1'));
    await tester.pumpAndSettle();
    expect(find.text('Folder One'), findsOneWidget);

    await peopleAnswer(tester);

    expect(find.text('Folder One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);
  });

  testWidgets('people arriving late leave focus on the card that had it', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    Focus.of(tester.element(find.text('Folder One').first)).requestFocus();
    await tester.pumpAndSettle();

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      Focus.of(tester.element(find.text('Folder One').first)),
    );
  });

  testWidgets(
    'smart search rows lead a descriptive query and take D-pad focus',
    (tester) async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
      GetIt.instance.registerSingletonAsync<SeerrRepository>(
        () async => _FakeSeerrRepository(),
      );
      pluginSync.smartAnswer = {
        'Ready': true,
        'Items': [
          {'Id': 's1', 'Name': 'Smart One', 'Type': 'Movie'},
        ],
        'Seerr': [
          {'id': 7, 'mediaType': 'movie', 'title': 'Seerr Smart'},
        ],
      };
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SearchScreen(initialQuery: 'one two three four'),
        ),
      );
      // The TV field's cursor keeps blinking, so this never settles.
      Future<void> settle() => tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        await settle();
      }

      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Smart Search'), lessThan(top('Smart Search on Seerr')));
      expect(top('Smart Search on Seerr'), lessThan(top('Movies')));

      FocusNode cardNode(String title) =>
          Focus.of(tester.element(find.text(title).first));
      cardNode('Smart One').requestFocus();
      await settle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle();
      expect(FocusManager.instance.primaryFocus, cardNode('Seerr Smart'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle();
      expect(FocusManager.instance.primaryFocus, cardNode('Movie One'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await settle();
      expect(FocusManager.instance.primaryFocus, cardNode('Seerr Smart'));

      itemsApi.people!.complete({'Items': []});
      await settle();
    },
  );

  testWidgets('a short query keeps the library rows above smart search', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    GetIt.instance.registerSingletonAsync<SeerrRepository>(
      () async => _FakeSeerrRepository(),
    );
    pluginSync.smartAnswer = {
      'Ready': true,
      'Items': [
        {'Id': 's1', 'Name': 'Smart One', 'Type': 'Movie'},
      ],
      'Seerr': [
        {'id': 7, 'mediaType': 'movie', 'title': 'Seerr Smart'},
      ],
    };
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one two'),
      ),
    );
    // The TV field's cursor keeps blinking, so this never settles.
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Movies'), lessThan(top('Smart Search')));

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets('top results mix library titles with ones to request', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    GetIt.instance.registerSingletonAsync<SeerrRepository>(
      () async => _FakeSeerrRepository([
        SeerrDiscoverItem.fromJson(const {
          'id': 9,
          'mediaType': 'movie',
          'title': 'Requestable One',
        }),
      ]),
    );
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one'),
      ),
    );
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(top('Top results'), lessThan(top('Movies')));
    // The library title shows in the top row and again in its own row.
    expect(find.text('Movie One'), findsNWidgets(2));
    // The title to request joins the top row, above the library rows; its
    // own row sits below them, out of view here.
    expect(top('Requestable One'), lessThan(top('Movies')));
    expect(find.text('To request: 1'), findsOneWidget);

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets(
    'remakes share a card, Movies lists what to request, a chip narrows',
    (tester) async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
      GetIt.instance.registerSingletonAsync<SeerrRepository>(
        () async => _FakeSeerrRepository([
          SeerrDiscoverItem.fromJson(const {
            'id': 21,
            'mediaType': 'movie',
            'title': 'One',
            'releaseDate': '2003-11-21',
            'voteCount': 10000,
          }),
          SeerrDiscoverItem.fromJson(const {
            'id': 22,
            'mediaType': 'movie',
            'title': 'One',
            'releaseDate': '2013-11-27',
            'voteCount': 2000,
          }),
        ]),
      );
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SearchScreen(initialQuery: 'one'),
        ),
      );
      Future<void> settle() => tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        await settle();
      }

      // The library movie and both versions to request.
      expect(find.text('Movies: 3'), findsOneWidget);
      expect(find.text('To request: 2'), findsOneWidget);
      // The rows show the 2003 film once, standing for the remake too.
      expect(find.text('2003 · +1 version'), findsWidgets);
      expect(find.text('2013'), findsNothing);

      await tester.tap(find.text('2010s'));
      await settle();
      expect(find.text('To request: 1'), findsOneWidget);
      expect(find.text('2013'), findsWidgets);
      // The library movie has no year, so the decade hides it.
      expect(find.text('Movie One'), findsNothing);

      // The same chip again shows everything.
      await tester.tap(find.text('2010s'));
      await settle();
      expect(find.text('To request: 2'), findsOneWidget);

      itemsApi.people!.complete({'Items': []});
      await settle();
    },
  );

  // The mic is the trailing icon in the pill, so right reaches it and left
  // comes back.
  testWidgets('TV D-pad moves from the field to the mic and back', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    bool micFocused() =>
        Focus.of(tester.element(find.byIcon(Icons.mic_none))).hasFocus;
    expect(micFocused(), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(micFocused(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(micFocused(), isFalse);
  });

  /// TV search with the mic in focus, and the recognizer answering whether
  /// it exists through [initialize]. Windows asks for no microphone permission.
  Future<FocusNode> focusTvMic(
    WidgetTester tester,
    Future<bool> Function() initialize,
  ) async {
    const speech = MethodChannel('plugin.csdcorp.com/speech_to_text');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      speech,
      (call) async => call.method == 'initialize' ? initialize() : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        speech,
        null,
      ),
    );
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    // Held on to, since the button shows a spinner while it starts.
    final mic = Focus.of(tester.element(find.byIcon(Icons.mic_none)));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(mic.hasPrimaryFocus, isTrue);
    return mic;
  }

  testWidgets('TV gives the mic its focus back when voice search cant start', (
    tester,
  ) async {
    final mic = await focusTvMic(tester, () async => false);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 500));
    expect(mic.hasPrimaryFocus, isTrue);
    // Lets the error's snackbar run out.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a voice search failing under another screen leaves it alone', (
    tester,
  ) async {
    final answer = Completer<bool>();
    final mic = await focusTvMic(tester, () => answer.future);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold())),
    );
    await tester.pump(const Duration(seconds: 1));
    final covering = FocusManager.instance.primaryFocus;

    answer.complete(false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(mic.hasPrimaryFocus, isFalse);
    expect(FocusManager.instance.primaryFocus, covering);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a partial name shows what the person directed first', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    SeerrDiscoverItem m(int id, String title, String job, String date) =>
        SeerrDiscoverItem.fromJson({
          'id': id,
          'mediaType': 'movie',
          'title': title,
          'releaseDate': date,
          'posterPath': '/p.jpg',
          'job': job,
        });
    GetIt.instance.registerSingletonAsync<SeerrRepository>(
      () async => _FakeSeerrRepository(
        [
          SeerrDiscoverItem.fromJson(const {
            'id': 1,
            'mediaType': 'movie',
            'title': 'Wes and Kyra',
          }),
          SeerrDiscoverItem.fromJson(const {
            'id': 5655,
            'mediaType': 'person',
            'name': 'Wes Anderson',
          }),
        ],
        SeerrPersonCombinedCredits(
          crew: [
            m(11, 'Asteroid City', 'Director', '2023-06-16'),
            m(11, 'Asteroid City', 'Producer', '2023-06-16'),
            m(10, 'Rushmore', 'Director', '1998-09-17'),
            m(12, 'Bottle Rocket', 'Director', '1996-02-21'),
          ],
        ),
      ),
    );
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'wes and'),
      ),
    );
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(find.text('Directed by Wes Anderson'), findsOneWidget);
    expect(top('Directed by Wes Anderson'), lessThan(top('Movies')));
    // One card per title, even with two jobs on it.
    expect(find.text('Asteroid City'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Asteroid City')).dx,
      lessThan(tester.getTopLeft(find.text('Rushmore')).dx),
    );

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets('an award query opens the collection it names', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    itemsApi.extra = const [
      {'Id': 'oscar2', 'Name': 'Oscar · Melhor Animação', 'Type': 'BoxSet'},
      {'Id': 'oscar1', 'Name': 'Oscar · Melhor Filme', 'Type': 'BoxSet'},
    ];
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'oscar melhor'),
      ),
    );
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(find.text('Winner Film'), findsOneWidget);
    expect(top('Winner Film'), lessThan(top('Movie One')));

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets('the server rows lead and the person titles join Movies', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    GetIt.instance.registerSingletonAsync<SeerrRepository>(
      () async => _FakeSeerrRepository(),
    );
    pluginSync.understandAnswer = {
      'Rows': [
        {
          'Id': 'person',
          'Kind': 'person',
          'Title': 'Dirigidos por Wes Anderson',
          'Person': {'Name': 'Wes Anderson', 'TmdbId': 5655, 'Role': 'directing'},
          'Entries': [
            {
              'Item': {'Id': 'lib1', 'Name': 'Rushmore', 'Type': 'Movie'},
            },
            {
              'Seerr': {
                'id': 11,
                'mediaType': 'movie',
                'title': 'Asteroid City',
              },
            },
          ],
        },
      ],
    };
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'wes and'),
      ),
    );
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(find.text('Dirigidos por Wes Anderson'), findsOneWidget);
    expect(top('Dirigidos por Wes Anderson'), lessThan(top('Movies')));
    expect(find.text('Asteroid City'), findsOneWidget);
    // The person's library title is also in the Movies row, first.
    expect(find.text('Rushmore'), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Rushmore').last).dx,
      lessThan(tester.getTopLeft(find.text('Movie One')).dx),
    );

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets('typing on desktop offers the server names, Enter picks one', (
    tester,
  ) async {
    pluginSync.suggestAnswer = [
      {'Text': 'Wes Anderson', 'Kind': 'Person', 'InLibrary': true},
      {'Text': 'Westworld', 'Kind': 'Series', 'InLibrary': true},
    ];
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), 'wes');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(pluginSync.suggestAsked, contains('wes'));
    expect(find.text('Wes Anderson'), findsOneWidget);
    expect(find.text('Westworld'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Westworld',
    );
    // Picking closes the list.
    expect(find.text('Wes Anderson'), findsNothing);

    itemsApi.people?.complete({'Items': []});
    await tester.pump(const Duration(seconds: 1));
  });
}
