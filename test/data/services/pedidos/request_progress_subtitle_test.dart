import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:moonfin/ui/widgets/pedidos/request_island.dart';

RequestProgress _p(Map<String, Object?> extra) => RequestProgress.fromJson({
  'pedido_id': '95',
  'tmdb': '969681',
  'tipo': 'movie',
  'titulo': 'Homem-Aranha',
  'etapa': 'pronto',
  'fase': 'pronto',
  'etapa_legenda': true,
  ...extra,
})!;

final _waiting = _p({
  'legenda': 'buscando',
  'legenda_ptbr': false,
  'horarios': {'pronto': '2026-12-25T15:59:00-03:00'},
});
final _done = _p({
  'legenda': 'pronta',
  'legenda_ptbr': true,
  'horarios': {
    'pronto': '2026-12-25T15:59:00-03:00',
    'completo': '2026-12-25T16:05:00-03:00',
  },
});

void main() {
  test('a playable film still waits for its subtitle, as a step', () {
    expect(_waiting.stage, RequestStage.subtitle);
    expect(_waiting.stage.isOpen, isTrue);
    expect(_waiting.steps.length, 4);
    expect(_waiting.isMeasured, isFalse);
    expect(requestLine(_waiting), 'Buscando a legenda');
    expect(
      _waiting.since,
      DateTime.parse('2026-12-25T15:59:00-03:00').toLocal(),
    );
  });

  test('ready counts from the moment everything arrived', () {
    expect(_done.stage, RequestStage.ready);
    expect(
      _done.times[RequestStage.ready],
      DateTime.parse('2026-12-25T16:05:00-03:00').toLocal(),
    );
    expect(
      _done.times[RequestStage.subtitle],
      DateTime.parse('2026-12-25T15:59:00-03:00').toLocal(),
    );
  });

  test('an older server keeps three steps', () {
    final r = _p({
      'etapa_legenda': null,
      'horarios': {'pronto': '2026-12-25T15:59:00-03:00'},
    });
    expect(r.stage, RequestStage.ready);
    expect(r.steps.length, 3);
    expect(r.times[RequestStage.ready], isNotNull);
  });

  test('one alert, when the subtitle completes it', () async {
    final s = RequestProgressService();
    addTearDown(s.dispose);
    final news = <RequestProgressEvent>[];
    s.events.listen(news.add);
    s.apply([
      _p({'etapa': 'preparo', 'fase': 'preparo'}),
    ]);
    s.apply([_waiting]);
    s.apply([_done]);
    await Future<void>.delayed(Duration.zero);
    expect(news.length, 1);
    expect(news.single.becameReady, isTrue);
    expect(news.single.subtitleArrived, isFalse);
  });
}
