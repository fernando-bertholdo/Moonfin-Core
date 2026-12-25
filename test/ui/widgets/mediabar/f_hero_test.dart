import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/data/models/media_bar_state.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/utils/home_f_hero.dart';
import 'package:moonfin/data/viewmodels/media_bar_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/home/home_row_card_image.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';
import 'package:moonfin/ui/widgets/media_bar.dart';
import 'package:moonfin/ui/widgets/mediabar/f_hero_info.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Backdrops extends Mock implements BackgroundService {}

class _ViewModel extends ChangeNotifier implements MediaBarViewModel {
  static const _items = [
    MediaBarSlideItem(
      itemId: 'a',
      serverId: 's',
      title: 'Alpha',
      year: 2020,
      tmdbId: '11',
      overview: 'A plot.',
    ),
    MediaBarSlideItem(itemId: 'b', serverId: 's', title: 'Beta', year: 2021),
  ];

  @override
  List<MediaBarSlideItem> get items => _items;

  @override
  MediaBarState get state => const MediaBarReady(_items);

  @override
  Map<String, double> ratingsFor(String itemId) => const {};

  @override
  Future<void> ensureRatings(String itemId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.mediaBarAutoAdvance, false);
    await prefs.set(
      UserPreferences.mediaBarMode,
      UserPreferences.mediaBarModeMoonfin,
    );
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
    MediaBar.arrivedTmdbIds.value = const {};
    final manager = PlaybackManager();
    GetIt.instance
      ..registerSingleton<BackgroundService>(_Backdrops())
      ..registerSingleton<PlaybackManager>(manager)
      ..registerSingleton<PlaybackArbiter>(PlaybackArbiter())
      ..registerSingleton<ScreensaverController>(
        ScreensaverController(prefs, manager),
      );
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    GetIt.instance<ScreensaverController>().dispose();
    GetIt.instance<PlaybackManager>().dispose();
    await GetIt.instance.reset();
  });

  Future<void> pumpBar(
    WidgetTester tester, {
    Size window = const Size(1920, 1080),
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          body: MediaBar(
            viewModel: _ViewModel(),
            prefs: prefs,
            height: window.height,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('peek cards swap the default bar for the F hero', (tester) async {
    await pumpBar(tester);
    expect(find.byType(FHeroInfo), findsOneWidget);
    expect(find.text('More info'), findsOneWidget);
    expect(find.text('FEATURED'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a title that just arrived says so', (tester) async {
    MediaBar.arrivedTmdbIds.value = const {'11'};
    await pumpBar(tester);
    expect(find.text('ARRIVED'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the F hero also takes the short banner\'s place', (
    tester,
  ) async {
    await prefs.set(
      UserPreferences.mediaBarMode,
      UserPreferences.mediaBarModeBanner,
    );
    expect(MediaBar.fHeroTakesOver(prefs), isTrue);
    await pumpBar(tester);
    expect(find.byType(FHeroInfo), findsOneWidget);
    await unmount(tester);
  });

  test('styles picked on purpose keep their own bar', () async {
    await prefs.set(
      UserPreferences.mediaBarMode,
      UserPreferences.mediaBarModeMakd,
    );
    expect(MediaBar.fHeroTakesOver(prefs), isFalse);
  });

  testWidgets('without peek cards the default bar stays', (tester) async {
    await prefs.set(UserPreferences.homePeekCards, false);
    await pumpBar(tester);
    expect(find.byType(FHeroInfo), findsNothing);
    await unmount(tester);
  });

  test('peek cards draw Classic rows as Modern on desktop only', () async {
    await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.v1);
    expect(effectiveHomeRowsStyle(prefs), HomeRowsStyle.v2);
    expect(prefs.get(UserPreferences.homeRowsStyle), HomeRowsStyle.v1);
    await prefs.set(UserPreferences.homePeekCards, false);
    expect(effectiveHomeRowsStyle(prefs), HomeRowsStyle.v1);
    await prefs.set(UserPreferences.homePeekCards, true);
    await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.carousel);
    expect(effectiveHomeRowsStyle(prefs), HomeRowsStyle.carousel);
  });

  FHeroDots dots(WidgetTester tester) =>
      tester.widget<FHeroDots>(find.byType(FHeroDots));
  FHeroStop? stop(WidgetTester tester) =>
      tester.widget<FHeroInfo>(find.byType(FHeroInfo)).stop;

  testWidgets('one dot per title, the current one with the ring', (
    tester,
  ) async {
    await pumpBar(tester);
    expect(dots(tester).count, 2);
    expect(dots(tester).active, 0);
    await unmount(tester);
  });

  /// The bar with the keyboard on it, and the places it opened.
  Future<List<String>> pumpFocusedBar(
    WidgetTester tester, {
    VoidCallback? onNavigateLeft,
  }) async {
    tester.view.physicalSize = const Size(1512, 954);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    final node = FocusNode();
    addTearDown(node.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: MediaBar(
              viewModel: _ViewModel(),
              prefs: prefs,
              height: 954,
              focusNode: node,
              onNavigateLeft: onNavigateLeft,
            ),
          ),
        ),
      ],
      onException: (_, state, _) => opened.add(state.uri.toString()),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('en')],
        routerConfig: router,
      ),
    );
    await tester.pump();
    node.requestFocus();
    await tester.pump();
    await tester.pump();
    return opened;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('Right walks the buttons, then the titles, and stays there', (
    tester,
  ) async {
    await pumpFocusedBar(tester);
    expect(stop(tester), FHeroStop.play);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(stop(tester), FHeroStop.info);
    expect(dots(tester).active, 0);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(stop(tester), FHeroStop.dots);
    expect(dots(tester).active, 0);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(stop(tester), FHeroStop.dots);
    expect(dots(tester).active, 1);
    expect(find.text('2 of 2'), findsOneWidget);
    // The last title is the end of the line.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(stop(tester), FHeroStop.dots);
    expect(dots(tester).active, 1);
    await unmount(tester);
  });

  testWidgets('Left comes back the same way and then leaves the hero', (
    tester,
  ) async {
    var left = 0;
    await pumpFocusedBar(tester, onNavigateLeft: () => left++);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(dots(tester).active, 1);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(dots(tester).active, 0);
    expect(stop(tester), FHeroStop.dots);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(stop(tester), FHeroStop.info);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(stop(tester), FHeroStop.play);
    expect(left, 0);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(left, 1);
    await unmount(tester);
  });

  testWidgets('Enter on the dots goes to Watch of the title chosen', (
    tester,
  ) async {
    final opened = await pumpFocusedBar(tester);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, isEmpty);
    expect(stop(tester), FHeroStop.play);
    expect(dots(tester).active, 1);
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, hasLength(1));
    expect(opened.single, contains('/b'));
    expect(opened.single, contains('autoPlay=true'));
    await unmount(tester);
  });

  testWidgets('Enter on More info opens the page without playing', (
    tester,
  ) async {
    final opened = await pumpFocusedBar(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, hasLength(1));
    expect(opened.single, contains('/a'));
    expect(opened.single, isNot(contains('autoPlay=true')));
    await unmount(tester);
  });

  testWidgets('a key holds the title for a while, then the count returns', (
    tester,
  ) async {
    await prefs.set(UserPreferences.mediaBarAutoAdvance, true);
    await prefs.set(UserPreferences.mediaBarIntervalMs, 10000);
    // A trailer on its way would keep the title in place longer.
    await prefs.set(UserPreferences.mediaBarTrailerPreview, false);
    // The bar only moves on by itself while the app is on Home.
    await appRouter.routerDelegate.setNewRoutePath(
      appRouter.configuration.findMatch(Uri.parse(Destinations.home)),
    );
    await pumpFocusedBar(tester);
    expect(dots(tester).held, isFalse);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(dots(tester).held, isTrue);
    await tester.pump(const Duration(seconds: 15));
    expect(dots(tester).active, 0);
    expect(dots(tester).held, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 600));
    expect(dots(tester).held, isFalse);
    expect(dots(tester).active, 0);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 600));
    expect(dots(tester).active, 1);
    await unmount(tester);
  });

  FHeroDotsState ring(WidgetTester tester) =>
      tester.state<FHeroDotsState>(find.byType(FHeroDots));

  Future<void> pumpDots(
    WidgetTester tester, {
    int active = 2,
    bool held = false,
    double? Function()? progress,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: FHeroDots(
          count: 6,
          active: active,
          held: held,
          progress: progress,
        ),
      ),
    ),
  );

  testWidgets('the ring closes with the title\'s turn and holds when paused', (
    tester,
  ) async {
    double? progress = 0.25;
    await pumpDots(tester, progress: () => progress);
    await tester.pump(const Duration(milliseconds: 20));
    expect(ring(tester).ring, closeTo(0.25, 0.01));
    progress = 0.8;
    await tester.pump(const Duration(milliseconds: 100));
    expect(ring(tester).ring, closeTo(0.8, 0.01));
    progress = null;
    await tester.pump(const Duration(milliseconds: 100));
    expect(ring(tester).ring, closeTo(0.8, 0.01));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the ring glides whole to the next dot and starts over', (
    tester,
  ) async {
    var progress = 0.5;
    await pumpDots(tester, progress: () => progress);
    await tester.pump(const Duration(milliseconds: 20));
    progress = 0;
    await pumpDots(tester, active: 3, progress: () => progress);
    // It leaves from what was on screen, with no jump in place or in fill.
    expect(ring(tester).position, closeTo(2, 0.01));
    expect(ring(tester).ring, closeTo(0.5, 0.01));
    await tester.pump(const Duration(milliseconds: 230));
    expect(ring(tester).position, closeTo(2.5, 0.05));
    expect(ring(tester).ring, 1);
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pumpAndSettle();
    expect(ring(tester).position, 3);
    expect(ring(tester).ring, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a held ring stays whole', (tester) async {
    await pumpDots(tester, held: true);
    expect(ring(tester).ring, 1);
    await pumpDots(tester, active: 3, held: true);
    await tester.pumpAndSettle();
    expect(ring(tester).ring, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the ring asks for no frames between its steps or while held', (
    tester,
  ) async {
    double? progress = 0.25;
    await pumpDots(tester, progress: () => progress);
    await tester.pumpAndSettle();
    // A vsync ticker would keep a frame scheduled at all times.
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.binding.hasScheduledFrame, isFalse);
    progress = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  test('the words follow the window, within a readable range', () {
    expect(FHeroMetrics.forWindow(const Size(1512, 954)).scale, 1);
    expect(FHeroMetrics.forWindow(const Size(900, 600)).scale, 0.9);
    expect(
      FHeroMetrics.forWindow(const Size(1728, 1080)).scale,
      closeTo(1.13, 0.01),
    );
    expect(FHeroMetrics.forWindow(const Size(3840, 2160)).scale, 1.35);
    // A wide but short window follows its height.
    expect(FHeroMetrics.forWindow(const Size(2560, 954)).scale, 1);
  });

  testWidgets('the words take a small corner of a laptop window', (
    tester,
  ) async {
    await pumpBar(tester, window: const Size(1512, 954));
    final words = tester.getSize(find.byType(FHeroInfo));
    expect(words.width, lessThan(1512 * 0.4));
    expect(words.height, lessThan(954 * 0.3));
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  test('the F hero keeps to six titles', () {
    expect(fHeroMaxSlides, 6);
  });

  test('Continue Watching and Next Up lie down under peek cards', () async {
    const resume = HomeRow(
      id: 'resume',
      title: 'Continue Watching',
      rowType: HomeRowType.resume,
    );
    const nextUp = HomeRow(
      id: 'nextup',
      title: 'Next Up',
      rowType: HomeRowType.nextUp,
    );
    const latest = HomeRow(
      id: 'latest',
      title: 'Latest',
      rowType: HomeRowType.latestMedia,
    );
    await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.v1);
    for (final row in [resume, nextUp]) {
      expect(isHomeRowModern(row, prefs), isFalse);
      expect(homeRowImageTypeForRow(row, prefs), ImageType.thumb);
    }
    expect(isHomeRowModern(latest, prefs), isTrue);
    await prefs.set(UserPreferences.homePeekCards, false);
    expect(isHomeFContinueRow(resume, prefs), isFalse);
  });
}
