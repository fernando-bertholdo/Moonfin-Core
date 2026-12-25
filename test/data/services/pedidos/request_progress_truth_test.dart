import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:moonfin/ui/widgets/pedidos/request_island.dart';

RequestProgress _p(Map<String, Object?> extra) => RequestProgress.fromJson({
  'pedido_id': '1',
  'tmdb': '1649403',
  'tipo': 'movie',
  'titulo': 'The Faith Tour',
  ...extra,
})!;

void main() {
  final now = DateTime(2026, 12, 25, 0, 9);

  test(
    'an item merely queued on an old server reads as queued, not search',
    () {
      final r = _p({
        'etapa': 'busca',
        'horarios': {
          'pedido': '2026-12-25T00:04:00-03:00',
          'busca': '2026-12-25T00:05:00-03:00',
        },
      });
      expect(r.stage, RequestStage.queued);
      expect(r.isMeasured, isFalse);
      expect(r.overall, 0);
      expect(r.since, DateTime.parse('2026-12-25T00:05:00-03:00').toLocal());
    },
  );

  test('the new contract: queued, slow, with the chosen version', () {
    final r = _p({
      'etapa': 'pedido',
      'fase': 'fila',
      'lento': true,
      'versao': '1080p HEVC · 5 GB',
      'horarios': {
        'pedido': '2026-12-25T00:04:00-03:00',
        'fila': '2026-12-25T00:05:00-03:00',
      },
    });
    expect(r.stage, RequestStage.queued);
    expect(r.since, DateTime.parse('2026-12-25T00:05:00-03:00').toLocal());
    expect(r.slow, isTrue);
    expect(r.version, '1080p HEVC · 5 GB');
    expect(
      r.requestedAt,
      DateTime.parse('2026-12-25T00:04:00-03:00').toLocal(),
    );
  });

  test('preparing shows what is really happening, % only when measured', () {
    final d = _p({'etapa': 'preparo', 'passo': 'baixando', 'progresso': .42});
    expect(requestLine(d, now: now), 'Baixando na nuvem · 42%');
    expect(d.isMeasured, isTrue);
    expect(d.overall, closeTo((1 + .42) / 2, 1e-9));
    final a = _p({'etapa': 'biblioteca'});
    expect(a.stage, RequestStage.preparing);
    expect(requestLine(a, now: now), 'Adicionando à biblioteca');
    expect(a.overall, .5);
    expect(requestLine(_p({'etapa': 'preparo'}), now: now), 'Preparando');
  });

  test('queue line counts minutes, amber wording when slow', () {
    final t = DateTime(2026, 12, 25, 0, 4);
    final r = RequestProgress(
      id: '1',
      isTv: false,
      tmdbId: 1,
      title: 'T',
      stage: RequestStage.queued,
      text: '',
      detail: null,
      fraction: null,
      hasPortugueseSubtitle: false,
      times: {RequestStage.queued: t},
    );
    expect(requestLine(r, now: now), 'Na fila · há 5 min');
    final slow = RequestProgress(
      id: '1',
      isTv: false,
      tmdbId: 1,
      title: 'T',
      stage: RequestStage.queued,
      text: '',
      detail: null,
      fraction: null,
      hasPortugueseSubtitle: false,
      times: {RequestStage.queued: DateTime(2026, 12, 24, 23, 44)},
      slow: true,
    );
    expect(requestLine(slow, now: now), 'Na fila há 25 min');
    expect(
      requestAgo(DateTime(2026, 12, 24, 22, 59), now: now),
      'há 1 h 10 min',
    );
  });
}
