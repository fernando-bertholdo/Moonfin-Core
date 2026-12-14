import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/home_row.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/home/home_live_catalog.dart';
import 'package:moonfin/ui/widgets/focus/row_glide.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

AggregatedItem film(
  String id, {
  bool logo = true,
  bool backdrop = true,
  bool played = false,
  String type = 'Movie',
  double rating = 7,
}) => AggregatedItem(
  id: id,
  serverId: 's',
  rawData: {
    'Id': id,
    'Type': type,
    'CommunityRating': rating,
    'ImageTags': {'Primary': 'p', if (logo) 'Logo': 'l'},
    'BackdropImageTags': [if (backdrop) 'b'],
    'UserData': {'Played': played},
  },
);

HomeRow row(String id, List<AggregatedItem> items, {HomeRowType? type}) =>
    HomeRow(
      id: id,
      title: id,
      rowType: type ?? HomeRowType.pluginDynamic,
      items: items,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late UserPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.v1);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
  });

  tearDown(() {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
  });

  test('the template keeps out what would look unfinished', () {
    expect(HomeLiveCatalog.fitsTemplate(film('a')), isTrue);
    expect(HomeLiveCatalog.fitsTemplate(film('b', logo: false)), isFalse);
    expect(HomeLiveCatalog.fitsTemplate(film('c', backdrop: false)), isFalse);
    expect(HomeLiveCatalog.fitsTemplate(film('d', played: true)), isFalse);
    expect(HomeLiveCatalog.fitsTemplate(film('e', type: 'Episode')), isFalse);
  });

  test('every other row gets one featured card, never first, never twice', () {
    final live = HomeLiveCatalog(prefs: prefs, seed: 1);
    addTearDown(live.dispose);
    List<AggregatedItem> items(String p) => [
      for (var i = 0; i < 10; i++) film('$p$i', logo: i != 2),
    ];
    final rows = [
      row('r1', items('a')),
      row('r2', items('b')),
      row('r3', items('c')),
      row('r4', items('d')),
    ];
    live.plan(rows);
    expect(live.featuredIndex('r1'), isNull);
    expect(live.featuredIndex('r3'), isNull);
    for (final id in ['r2', 'r4']) {
      final index = live.featuredIndex(id);
      expect(index, isNotNull);
      expect(HomeLiveCatalog.featuredSlots, contains(index));
      expect(index, isNot(2), reason: 'no logo there');
    }
    // A second plan keeps what the first decided.
    final before = live.featuredIndex('r2');
    live.plan(rows);
    expect(live.featuredIndex('r2'), before);
  });

  test('a row of new arrivals that fits becomes the spotlight', () {
    final live = HomeLiveCatalog(prefs: prefs, seed: 1);
    addTearDown(live.dispose);
    final latest = row('latest', [
      for (var i = 0; i < 8; i++) film('n$i'),
    ], type: HomeRowType.latestMedia);
    final changed = live.plan([
      row('resume', [film('x')], type: HomeRowType.resume),
      latest,
    ]);
    expect(changed, isTrue);
    expect(live.isSpotlight('latest'), isTrue);
    expect(live.baseOpen('latest', 5), 1);
    expect(live.rowTakesPart(latest), isFalse);
  });

  test('a ragged row of arrivals stays a plain row', () {
    final live = HomeLiveCatalog(prefs: prefs, seed: 1);
    addTearDown(live.dispose);
    live.plan([
      row('latest', [
        for (var i = 0; i < 8; i++) film('n$i', logo: i.isEven),
      ], type: HomeRowType.latestMedia),
    ]);
    expect(live.spotlightRowId, isNull);
  });

  test('hero titles are never featured again in a row', () {
    final live = HomeLiveCatalog(prefs: prefs, seed: 1)
      ..heroIds = {'b1', 'b2', 'b3', 'b4'};
    addTearDown(live.dispose);
    live.plan([
      row('r1', [for (var i = 0; i < 8; i++) film('a$i')]),
      row('r2', [for (var i = 0; i < 8; i++) film('b$i')]),
    ]);
    expect(live.featuredIndex('r2'), isNull);
  });

  test('the glide counts wide cards before the focus', () {
    final glide = RowGlide(prefs)
      ..growth = 100
      ..baseOpen = (i) => i == 1 ? 1 : 0;
    glide.jumpTo(3);
    // Three cards before the focus, one of them 100 wider.
    expect(glide.scrollOffset(leading: 0, stride: 50), 3 * 50 + 100);
    expect(glide.baseExtent(1, 40), 140);
    expect(glide.baseExtent(2, 40), 40);
  });

  test('a row that refreshes keeps its featured title or drops it', () {
    final live = HomeLiveCatalog(prefs: prefs, seed: 3);
    addTearDown(live.dispose);
    final first = [for (var i = 0; i < 8; i++) film('a$i')];
    final second = [for (var i = 0; i < 8; i++) film('b$i')];
    live.plan([row('r1', first), row('r2', second)]);
    final at = live.featuredIndex('r2')!;
    final id = second[at].id;
    // The featured title moves one place, staying among the slots.
    final shifted = [...second]..removeAt(at);
    shifted.insert(at < 4 ? at + 1 : at - 1, second[at]);
    live.plan([row('r1', first), row('r2', shifted)]);
    expect(shifted[live.featuredIndex('r2')!].id, id);
    // And then leaves the row.
    live.plan([
      row('r1', first),
      row('r2', [for (var i = 0; i < 8; i++) film('c$i')]),
    ]);
    expect(live.featuredIndex('r2'), isNull);
  });
}
