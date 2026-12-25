import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/pedidos/request_progress.dart';
import 'package:server_core/server_core.dart';

class _Client implements MediaServerClient {
  @override
  ServerType get serverType => ServerType.jellyfin;
  @override
  String get baseUrl => 'http://home:8096';
  @override
  String? get accessToken => 'x';
  @override
  String? get userId => 'u';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('a request just sent is asked for at once, then in short steps', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    fakeAsync((async) {
      var asks = 0;
      var listed = false;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              asks++;
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: {
                    'pedidos': [
                      if (listed)
                        {
                          'pedido_id': '95',
                          'tmdb': '5',
                          'tipo': 'movie',
                          'fase': 'fila',
                        },
                    ],
                  },
                ),
              );
            },
          ),
        );
      final s = RequestProgressService(dio: dio, client: _Client.new);
      s.ensureStarted();
      async.elapse(const Duration(seconds: 60));
      expect(asks, 1, reason: 'idle: one question every two minutes');

      requestsSent.value++;
      async.elapse(const Duration(seconds: 1));
      expect(asks, 2);
      listed = true;
      async.elapse(const Duration(seconds: 3));
      expect(asks, 3);
      expect(s.open.single.id, '95');
      async.elapse(const Duration(seconds: 15));
      expect(asks, 3, reason: 'listed: back to the usual pace');
      s.dispose();
    });
  });
}
