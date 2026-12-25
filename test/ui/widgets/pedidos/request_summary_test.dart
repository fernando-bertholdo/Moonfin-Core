import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:moonfin/ui/widgets/pedidos/request_summary.dart';

RequestProgress _r(
  String id,
  RequestStage stage,
  String title, {
  bool tv = false,
}) => RequestProgress(
  id: id,
  isTv: tv,
  tmdbId: int.parse(id),
  title: title,
  stage: stage,
  text: '',
  detail: null,
  fraction: null,
  hasPortugueseSubtitle: false,
  times: const {},
);

String _t(RequestProgress r) => r.title;

void main() {
  test('one request keeps its own capsule', () {
    expect(
      requestsSummary([_r('1', RequestStage.preparing, 'Paprika')], _t),
      isNull,
    );
  });

  test('several count the open ones and name the one moving', () {
    final s = requestsSummary([
      _r('1', RequestStage.preparing, 'Paprika'),
      _r('2', RequestStage.queued, 'Ruptura', tv: true),
      _r('3', RequestStage.ready, 'Chihiro'),
    ], _t)!;
    expect(s.title, '2 a caminho · 1 pronto');
    expect(s.line, 'Paprika preparando');
  });

  test('only finished ones read as prontos', () {
    final s = requestsSummary([
      _r('1', RequestStage.ready, 'A'),
      _r('2', RequestStage.ready, 'B'),
      _r('3', RequestStage.ready, 'C'),
    ], _t)!;
    expect(s.title, '3 prontos');
    expect(s.line, 'A, B +1');
  });

  test('a batch of new requests shares one alert', () {
    final g = groupedRequestAlert([
      for (var i = 1; i <= 4; i++)
        RequestProgressEvent(_r('$i', RequestStage.queued, 'T$i')),
    ], _t)!;
    expect(g.headline, '4 pedidos recebidos');
    expect(g.body, 'T1, T2 e mais 2');
  });

  test('films finishing together', () {
    final g = groupedRequestAlert([
      RequestProgressEvent(
        _r('1', RequestStage.ready, 'A'),
        previous: RequestStage.preparing,
      ),
      RequestProgressEvent(
        _r('2', RequestStage.ready, 'B'),
        previous: RequestStage.preparing,
      ),
    ], _t)!;
    expect(g.headline, '2 filmes prontos');
    expect(g.allReady, isTrue);
  });

  test('the same request twice keeps its own alert', () {
    expect(
      groupedRequestAlert([
        RequestProgressEvent(
          _r('1', RequestStage.queued, 'A'),
          previous: RequestStage.queued,
        ),
        RequestProgressEvent(
          _r('1', RequestStage.preparing, 'A'),
          previous: RequestStage.queued,
        ),
      ], _t),
      isNull,
    );
  });

  test('mixed news is summed up', () {
    final g = groupedRequestAlert([
      RequestProgressEvent(
        _r('1', RequestStage.ready, 'A'),
        previous: RequestStage.preparing,
      ),
      RequestProgressEvent(_r('2', RequestStage.queued, 'B')),
    ], _t)!;
    expect(g.headline, '2 pedidos');
    expect(g.body, '1 pronto · 1 recebido');
  });
}
