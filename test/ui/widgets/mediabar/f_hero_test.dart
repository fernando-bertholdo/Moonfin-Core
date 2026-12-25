import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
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

  testWidgets('one dot per title, the current one a bar', (tester) async {
    await pumpBar(tester);
    final dots = tester.widget<FHeroDots>(find.byType(FHeroDots));
    expect(dots.count, 2);
    expect(dots.active, 0);
    await unmount(tester);
  });

  testWidgets('the bar fills with the title\'s turn and holds when paused', (
    tester,
  ) async {
    double? progress = 0.25;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: FHeroDots(count: 6, active: 2, progress: () => progress),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    FractionallySizedBox fill() =>
        tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox));
    expect(fill().widthFactor, closeTo(0.25, 0.01));
    progress = 0.8;
    await tester.pump(const Duration(milliseconds: 100));
    expect(fill().widthFactor, closeTo(0.8, 0.01));
    progress = null;
    await tester.pump(const Duration(milliseconds: 100));
    expect(fill().widthFactor, closeTo(0.8, 0.01));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the bar asks for no frames between its steps or while held', (
    tester,
  ) async {
    double? progress = 0.25;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: FHeroDots(count: 6, active: 2, progress: () => progress),
        ),
      ),
    );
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
