import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:server_core/server_core.dart';

class _Items extends Fake implements ItemsApi {
  Map<String, dynamic> userData = const {'Played': false};

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? mediaSourceId,
    String? fields,
  }) async => {'Id': itemId, 'UserData': userData};
}

class _Client extends Fake implements MediaServerClient {
  final items = _Items();
  @override
  String get baseUrl => 'http://server';
  @override
  String? get accessToken => 'token';
  @override
  String? get userId => 'u1';
  @override
  ServerType get serverType => ServerType.jellyfin;
  @override
  ItemsApi get itemsApi => items;
}

RequestProgress _ready(String id, int tmdb, Duration ago) => RequestProgress(
  id: id,
  isTv: false,
  tmdbId: tmdb,
  title: 't$id',
  stage: RequestStage.ready,
  text: '',
  detail: null,
  fraction: null,
  hasPortugueseSubtitle: false,
  times: {RequestStage.ready: DateTime.now().subtract(ago)},
);

RequestProgress _open(String id) => RequestProgress(
  id: id,
  isTv: false,
  tmdbId: 1,
  title: 'o',
  stage: RequestStage.preparing,
  text: '',
  detail: null,
  fraction: null,
  hasPortugueseSubtitle: false,
  times: const {},
);

void main() {
  late _Client client;
  late RequestProgressService s;
  setUp(() {
    client = _Client();
    s = RequestProgressService(client: () => client);
  });
  tearDown(() => s.dispose());

  test('a finished request leaves the capsule after an hour and the row after a day', () {
    s.apply([
      _open('1'),
      _ready('2', 129, const Duration(hours: 2)),
      _ready('3', 5, const Duration(hours: 25)),
    ]);
    expect(s.visibleInCapsule.map((r) => r.id), ['1']);
    expect(s.visible.map((r) => r.id), ['1', '2']);
  });

  test(
    'opening the title clears a finished request but not one on its way',
    () {
      s.apply([_open('1'), _ready('2', 129, const Duration(minutes: 5))]);
      s.dismissTitle(tmdbId: 1);
      s.dismissTitle(tmdbId: 129);
      expect(s.visible.map((r) => r.id), ['1']);
    },
  );

  test('starting to watch the library copy clears it', () async {
    s.apply([_ready('2', 129, const Duration(minutes: 5))]);
    s.noteLibraryId('2', 'abc');
    await Future<void>.delayed(Duration.zero);
    expect(s.visibleInCapsule, hasLength(1));
    client.items.userData = const {'PlaybackPositionTicks': 1200000000};
    s.apply([_ready('2', 129, const Duration(minutes: 5))]);
    await Future<void>.delayed(Duration.zero);
    expect(s.visibleInCapsule, isEmpty);
    expect(s.visible, isEmpty);
  });
}
