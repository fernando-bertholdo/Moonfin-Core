import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/browse/watchlist_spotlight.dart';

AggregatedItem _card(
  String id, {
  int? status,
  String? jellyfinId,
  String name = 'Gladiator',
}) => AggregatedItem(
  id: id,
  serverId: 'seerr',
  rawData: {
    'Name': name,
    'Type': 'Movie',
    'Overview': 'A general becomes a gladiator.',
    'ProductionYear': 2000,
    'RunTimeTicks': 155 * 60 * 10000000,
    'Genres': ['Action', 'Drama'],
    'SeerrMediaType': 'movie',
    'SeerrStatus': ?status,
    'JellyfinId': ?jellyfinId,
  },
);

void main() {
  group('watchlistActionFor', () {
    test('a title in the library plays', () {
      expect(
        watchlistActionFor(_card('1', status: 5, jellyfinId: 'jf')),
        WatchlistSpotlightAction.play,
      );
    });

    test('available without a library id falls back to the request page', () {
      expect(
        watchlistActionFor(_card('1', status: 5)),
        WatchlistSpotlightAction.request,
      );
    });

    test('a pending or processing title shows its request', () {
      expect(
        watchlistActionFor(_card('1', status: 2)),
        WatchlistSpotlightAction.viewRequest,
      );
      expect(
        watchlistActionFor(_card('1', status: 3)),
        WatchlistSpotlightAction.viewRequest,
      );
    });

    test('anything else can be requested', () {
      expect(watchlistActionFor(_card('1')), WatchlistSpotlightAction.request);
    });
  });

  Future<ScrollController> pump(
    WidgetTester tester, {
    required AggregatedItem item,
    required void Function(WatchlistSpotlightAction) onAction,
    VoidCallback? onRemove,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomScrollView(
            controller: controller,
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: WatchlistSpotlightDelegate(
                  item: item,
                  backdropUrl: null,
                  title: 'Watchlist',
                  totalCount: 143,
                  topInset: 64,
                  expandedHeight: 520,
                  horizontalPadding: 60,
                  onAction: onAction,
                  onRemove: onRemove,
                ),
              ),
              SliverList.builder(
                itemCount: 60,
                itemBuilder: (_, i) => SizedBox(height: 80, child: Text('$i')),
              ),
            ],
          ),
        ),
      ),
    );
    return controller;
  }

  testWidgets('open, it shows the title, details and actions', (tester) async {
    final actions = <WatchlistSpotlightAction>[];
    var removed = 0;
    await pump(
      tester,
      item: _card('98', status: 5, jellyfinId: 'jf'),
      onAction: actions.add,
      onRemove: () => removed++,
    );

    expect(find.text('Gladiator'), findsOneWidget);
    expect(find.text('Watchlist · 143 Items'), findsOneWidget);
    expect(find.text('2h 35m'), findsOneWidget);
    expect(find.text('Action · Drama'), findsOneWidget);
    expect(find.text('A general becomes a gladiator.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('watchlist_spotlight_primary')));
    await tester.tap(find.byKey(const ValueKey('watchlist_spotlight_remove')));
    expect(actions, [WatchlistSpotlightAction.play]);
    expect(removed, 1);
  });

  testWidgets('scrolled, it folds into the slim bar', (tester) async {
    final actions = <WatchlistSpotlightAction>[];
    final controller = await pump(
      tester,
      item: _card('98'),
      onAction: actions.add,
    );

    controller.jumpTo(1000);
    await tester.pump();

    final header = tester.getSize(find.byType(WatchlistSpotlight));
    expect(header.height, 64 + WatchlistSpotlightDelegate.barHeight);
    // The open details are gone and the bar names the title instead.
    expect(
      find.byKey(const ValueKey('watchlist_spotlight_primary')),
      findsNothing,
    );
    expect(find.text('Gladiator'), findsOneWidget);
    expect(find.text('2000 · 2h 35m'), findsOneWidget);

    await tester.tap(find.text('Request'));
    expect(actions, [WatchlistSpotlightAction.request]);
  });
}
