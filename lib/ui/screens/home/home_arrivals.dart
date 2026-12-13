import '../../../data/models/aggregated_item.dart';
import '../../../preference/user_preferences.dart';

/// Seerr media statuses that mean the title can be played: partly or fully
/// available.
const _kSeerrPlayable = {4, 5};

/// "New on your watchlist": which watchlist titles became available since the
/// last Home visit on this device, kept per profile and never synced.
class HomeArrivals {
  HomeArrivals._();

  static final Map<String, DateTime?> _sinceByScope = {};

  /// The previous visit, read once per app session for each profile; the
  /// visit is recorded as now. Null on the first visit ever, which marks
  /// nothing.
  static DateTime? since(UserPreferences prefs) {
    final scope = prefs.activeProfileScopeSuffix() ?? '';
    if (_sinceByScope.containsKey(scope)) return _sinceByScope[scope];
    final raw = prefs.get(UserPreferences.homeArrivalsLastVisit);
    final previous = raw.isEmpty ? null : DateTime.tryParse(raw);
    _sinceByScope[scope] = previous;
    prefs.set(
      UserPreferences.homeArrivalsLastVisit,
      DateTime.now().toUtc().toIso8601String(),
    );
    return previous;
  }

  static Set<String> opened(UserPreferences prefs) => prefs
      .get(UserPreferences.homeArrivalsOpened)
      .split(',')
      .where((id) => id.isNotEmpty)
      .toSet();

  /// Whether [item] arrived after [since] and wasn't opened yet.
  static bool isArrival(
    AggregatedItem item,
    DateTime? since,
    Set<String> opened,
  ) {
    if (since == null || item.serverId != 'seerr') return false;
    if (!_kSeerrPlayable.contains(item.seerrStatus)) return false;
    final added = DateTime.tryParse(
      item.rawData['SeerrMediaAddedAt']?.toString() ?? '',
    );
    if (added == null || !added.isAfter(since)) return false;
    return !opened.contains(item.id);
  }

  /// Drops [item]'s badge for good once it is opened. Keeps the last 200.
  static void markOpened(UserPreferences prefs, AggregatedItem item) {
    final ids = opened(prefs).toList()..remove(item.id);
    ids.add(item.id);
    final kept = ids.length > 200 ? ids.sublist(ids.length - 200) : ids;
    prefs.set(UserPreferences.homeArrivalsOpened, kept.join(','));
  }

  static void resetForTests() => _sinceByScope.clear();
}
