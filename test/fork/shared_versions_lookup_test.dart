import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/versoes/homelab_versions_client.dart';

/// Answers "searching" [searchingTimes] times, then a ready answer.
class _FakeApi implements HttpClientAdapter {
  _FakeApi(this.searchingTimes);
  final int searchingTimes;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    final body = calls <= searchingTimes
        ? {'estado': 'buscando'}
        : {
            'estado': 'pronto',
            'perfis': [
              {
                'id': 'geral',
                'nome': 'Mac e iPhone',
                'padrao': true,
                'opcao': {'id': 'v1', 'resumo': '4K HDR10+ · HEVC · 25 GB', 'pronta': true},
              },
            ],
          };
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

HomelabVersionsClient _client() => HomelabVersionsClient.forServer(
  serverBaseUrl: 'http://192.0.2.1:8096',
  token: 't',
)!;

void main() {
  test('the sheet joins the lookup the page started, no second search', () async {
    final api = _FakeApi(1);
    HomelabVersionsClient.adapterForCopies = () => api;

    final page = <DeviceOptionsState>[];
    final pageSub = SharedVersionsLookup.watch(_client(), tmdbId: 1, isTv: false)
        .listen((o) => page.add(o.state));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(page, [DeviceOptionsState.searching]);

    // The request sheet opens while the page is still searching.
    final sheet = <DeviceOptionsState>[];
    final sheetSub = SharedVersionsLookup.watch(_client(), tmdbId: 1, isTv: false)
        .listen((o) => sheet.add(o.state));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sheet, [DeviceOptionsState.searching]);

    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(page.last, DeviceOptionsState.ready);
    expect(sheet.last, DeviceOptionsState.ready);
    expect(api.calls, 2);
    await pageSub.cancel();
    await sheetSub.cancel();

    // Opened again later in the session: the answer is there at once.
    final again = <DeviceOptionsState>[];
    final s3 = SharedVersionsLookup.watch(_client(), tmdbId: 1, isTv: false)
        .listen((o) => again.add(o.state));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(again, [DeviceOptionsState.ready]);
    expect(api.calls, 2);
    await s3.cancel();
  });

  test('leaving before the answer stops asking', () async {
    final api = _FakeApi(100);
    HomelabVersionsClient.adapterForCopies = () => api;
    final sub = SharedVersionsLookup.watch(_client(), tmdbId: 2, isTv: false)
        .listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    final calls = api.calls;
    await Future<void>.delayed(const Duration(milliseconds: 4500));
    expect(api.calls, calls);
  });
}
