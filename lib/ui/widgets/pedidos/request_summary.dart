// Fork only. The words the request capsule and its alerts use when several
// requests are in view at once, apart from the drawing.
import '../../../data/services/pedidos/request_progress.dart';

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

String _shortStep(RequestStage s) => switch (s) {
  RequestStage.queued => 'na fila',
  RequestStage.preparing => 'preparando',
  RequestStage.subtitle => 'buscando a legenda',
  RequestStage.ready => 'pronto',
  RequestStage.comingSoon => 'em breve',
  RequestStage.needsAttention => 'precisa de atenção',
};

/// The capsule's title and line for several requests: open ones counted,
/// the one still moving named after them. Null for one or none, which the
/// capsule draws as before.
({String title, String line})? requestsSummary(
  List<RequestProgress> visible,
  String Function(RequestProgress) titleOf,
) {
  if (visible.length < 2) return null;
  final open = visible.where((r) => r.stage.isOpen).toList();
  final ready = visible.where((r) => r.stage == RequestStage.ready).toList();
  if (open.isEmpty) {
    final two = ready.take(2).map(titleOf).join(', ');
    return (
      title: _count(ready.length, 'pronto', 'prontos'),
      line: ready.length > 2 ? '$two +${ready.length - 2}' : two,
    );
  }
  final lead = open.first;
  // Its ring comes first, and the step would not fit after a long title.
  final leadLine = lead.stage == RequestStage.subtitle
      ? 'Buscando a legenda'
      : '${titleOf(lead)} ${_shortStep(lead.stage)}';
  return (title: requestsCount(visible), line: leadLine);
}

/// "1 a caminho · 2 prontos".
String requestsCount(List<RequestProgress> list) {
  final ready = list.where((r) => r.stage == RequestStage.ready).length;
  final open = list.length - ready;
  return [
    if (open > 0) '$open a caminho',
    if (ready > 0) _count(ready, 'pronto', 'prontos'),
  ].join(' · ');
}

String _names(
  List<RequestProgress> list,
  String Function(RequestProgress) titleOf,
) {
  final t = list.take(2).map(titleOf).join(', ');
  return list.length > 2 ? '$t e mais ${list.length - 2}' : t;
}

/// One alert for a burst of request news: a batch just sent, two films
/// finishing together. Null when the burst holds a single request, which
/// keeps its own alert.
({String headline, String body, bool allReady})? groupedRequestAlert(
  List<RequestProgressEvent> events,
  String Function(RequestProgress) titleOf,
) {
  final byId = <String, RequestProgressEvent>{};
  for (final e in events) {
    byId[e.request.id] = e;
  }
  final list = byId.values.toList();
  if (list.length < 2) return null;
  final ready = [
    for (final e in list)
      if (e.becameReady && !e.subtitleArrived) e.request,
  ];
  final fresh = [
    for (final e in list)
      if (e.previous == null && !e.becameReady) e.request,
  ];
  final subs = [
    for (final e in list)
      if (e.subtitleArrived) e.request,
  ];
  if (ready.length == list.length) {
    final movies = ready.every((r) => !r.isTv);
    final shows = ready.every((r) => r.isTv);
    final kind = movies
        ? 'filmes'
        : shows
        ? 'séries'
        : 'títulos';
    return (
      headline: '${ready.length} $kind prontos',
      body: _names(ready, titleOf),
      allReady: true,
    );
  }
  if (fresh.length == list.length) {
    return (
      headline: '${fresh.length} pedidos recebidos',
      body: _names(fresh, titleOf),
      allReady: false,
    );
  }
  if (subs.length == list.length) {
    return (
      headline: 'Legendas em português prontas',
      body: _names(subs, titleOf),
      allReady: false,
    );
  }
  final moving = list.length - ready.length - fresh.length - subs.length;
  return (
    headline: '${list.length} pedidos',
    body: [
      if (ready.isNotEmpty) _count(ready.length, 'pronto', 'prontos'),
      if (fresh.isNotEmpty) _count(fresh.length, 'recebido', 'recebidos'),
      if (moving > 0) _count(moving, 'andou', 'andaram'),
      if (subs.isNotEmpty) _count(subs.length, 'legenda', 'legendas'),
    ].join(' · '),
    allReady: false,
  );
}
