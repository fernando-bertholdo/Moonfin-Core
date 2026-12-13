import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/browse/watchlist_spotlight.dart';

AggregatedItem _card(
  String id, {
  int? status,
  String? jellyfinId,
  Map<String, Object>? extra,
}) => AggregatedItem(
  id: id,
  serverId: 'seerr',
  rawData: {
    'Name': 'Title $id',
    'Type': 'Movie',
    'Overview': 'A plot.',
    'SeerrMediaType': 'movie',
    'SeerrStatus': ?status,
    'JellyfinId': ?jellyfinId,
    ...?extra,
  },
);

void main() {
  test('the filters split available titles from requests', () {
    final available = _card(
      '1',
      status: SeerrMediaStatus.available,
      jellyfinId: 'j',
    );
    final requested = _card('2', status: SeerrMediaStatus.processing);
    final wanted = _card('3');
    bool keeps(WatchlistFilter f, AggregatedItem i) =>
        watchlistFilterKeeps(f, i);
    expect(keeps(WatchlistFilter.all, wanted), isTrue);
    expect(keeps(WatchlistFilter.available, available), isTrue);
    expect(keeps(WatchlistFilter.available, requested), isFalse);
    expect(keeps(WatchlistFilter.requested, requested), isTrue);
    expect(keeps(WatchlistFilter.requested, wanted), isFalse);
  });

  testWidgets('the kick says when and from where a title came in', (
    tester,
  ) async {
    late AppLocalizations l10n;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('pt', 'BR')],
        locale: const Locale('pt', 'BR'),
        home: Builder(
          builder: (context) {
            l10n = AppLocalizations.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    final now = DateTime(2026, 12, 13, 10);
    String? label(Map<String, Object> extra) =>
        watchlistAddedLabel(l10n, _card('1', extra: extra), now: now);
    expect(
      label({
        'MyListAddedAt': DateTime(2026, 12, 13, 8).toIso8601String(),
        'MyListSource': 'moonfin',
      }),
      'Entrou na lista hoje · pelo Moonfin',
    );
    expect(
      label({'MyListAddedAt': DateTime(2026, 12, 12, 23).toIso8601String()}),
      'Entrou na lista ontem',
    );
    expect(
      label({
        'MyListAddedAt': DateTime(2026, 11, 22).toIso8601String(),
        'MyListSource': 'letterboxd',
      }),
      'Entrou na lista há 21 dias · pelo Letterboxd',
    );
    expect(label({}), isNull);
  });

  testWidgets('the header shows the count, the filters and the order', (
    tester,
  ) async {
    WatchlistFilter? picked;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('pt', 'BR')],
        locale: const Locale('pt', 'BR'),
        home: Scaffold(
          body: WatchlistPanelHeader(
            title: 'Minha lista',
            totalCount: 143,
            filter: WatchlistFilter.all,
            onFilter: (f) => picked = f,
          ),
        ),
      ),
    );
    expect(find.text('143 títulos'), findsOneWidget);
    expect(find.text('Todos'), findsOneWidget);
    expect(
      find.textContaining('Mais recentes na lista', findRichText: true),
      findsOneWidget,
    );
    // Chips are as wide as their label, side by side.
    final todos = tester.getRect(find.text('Todos'));
    final pedidos = tester.getRect(find.text('Pedidos'));
    expect(
      tester.getSize(find.byKey(const ValueKey('watchlist_filter_all'))).width,
      lessThan(300),
    );
    expect(pedidos.left, greaterThan(todos.right));
    await tester.tap(find.text('Pedidos'));
    expect(picked, WatchlistFilter.requested);
  });

  testWidgets('a short panel keeps its buttons in view', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 420,
              height: 430,
              child: WatchlistPanel(
                item: _card(
                  '1',
                  extra: {'Overview': List.filled(60, 'word').join(' ')},
                ),
                backdropUrl: null,
                stillHeight: 180,
                onAction: (_) {},
                onRemove: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final button = tester.getRect(
      find.byKey(const ValueKey('watchlist_panel_primary')),
    );
    expect(button.bottom, lessThanOrEqualTo(430));
  });
}
