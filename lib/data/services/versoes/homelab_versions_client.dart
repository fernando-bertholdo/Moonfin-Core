// Fork only. Talks to the homelab versions API (homelab-versoes), which looks
// up the versions our debrids hold for a title and picks the best one for each
// kind of device before the request goes to Seerr. The API sits on the same
// host as the media server, on its own port, and takes the same token.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// The port the versions API listens on, next to the media server's.
const int homelabVersionsPort = 8097;

/// One device profile's pick, as the API words it. The texts arrive ready to
/// show, so the app never needs to know about codecs or debrids.
class DeviceVersionOption {
  final String id;
  final String note;
  final String summary;
  final bool ready;

  const DeviceVersionOption({
    required this.id,
    required this.note,
    required this.summary,
    required this.ready,
  });

  static DeviceVersionOption? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return DeviceVersionOption(
      id: id,
      note: (json['nota'] as String?) ?? '',
      summary: (json['resumo'] as String?) ?? '',
      ready: json['pronta'] == true,
    );
  }
}

/// A place the family watches on, such as the Mac and iPhone or the Roku.
class DeviceProfileChoice {
  final String id;
  final String name;
  final bool isDefault;
  final DeviceVersionOption? option;

  /// Another profile whose pick is the same version, so asking for both
  /// keeps a single copy.
  final String? sameAs;

  const DeviceProfileChoice({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.option,
    required this.sameAs,
  });

  static DeviceProfileChoice? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['nome'];
    if (id is! String || name is! String) return null;
    final sameAs = json['igual_a'];
    return DeviceProfileChoice(
      id: id,
      name: name,
      isDefault: json['padrao'] == true,
      option: DeviceVersionOption.fromJson(json['opcao']),
      sameAs: sameAs is String && sameAs.isNotEmpty ? sameAs : null,
    );
  }
}

/// One row of the full list, for whoever wants to pin a version by hand.
class ListedVersion {
  final String id;
  final String note;
  final String summary;
  final bool ready;
  final bool notRecommended;

  const ListedVersion({
    required this.id,
    required this.note,
    required this.summary,
    required this.ready,
    required this.notRecommended,
  });

  static ListedVersion? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    return ListedVersion(
      id: id,
      note: (json['nota'] as String?) ?? '',
      summary: (json['resumo'] as String?) ?? '',
      ready: json['pronta'] == true,
      notRecommended: json['nao_recomendada'] == true,
    );
  }
}

enum DeviceOptionsState { searching, ready, failed }

class DeviceOptions {
  final DeviceOptionsState state;
  final List<DeviceProfileChoice> profiles;
  final List<ListedVersion> versions;
  final String? notice;

  const DeviceOptions({
    required this.state,
    this.profiles = const [],
    this.versions = const [],
    this.notice,
  });

  static const failed = DeviceOptions(state: DeviceOptionsState.failed);

  factory DeviceOptions.fromJson(Map<String, dynamic> json) {
    final state = switch (json['estado']) {
      'pronto' => DeviceOptionsState.ready,
      'buscando' => DeviceOptionsState.searching,
      _ => DeviceOptionsState.failed,
    };
    final profiles = <DeviceProfileChoice>[
      for (final p in (json['perfis'] as List?) ?? const [])
        ?DeviceProfileChoice.fromJson(p),
    ];
    final versions = <ListedVersion>[
      for (final v in (json['versoes'] as List?) ?? const [])
        ?ListedVersion.fromJson(v),
    ];
    final notice = json['aviso'];
    return DeviceOptions(
      state: state,
      profiles: profiles,
      versions: versions,
      notice: notice is String && notice.isNotEmpty ? notice : null,
    );
  }
}

/// Which profile the app itself plays as. Everything Moonfin-Core runs on
/// (Mac, iPhone, iPad, Windows, the web app) plays the best versions, so it
/// asks as the overall profile.
const String ownDeviceProfile = 'geral';

class HomelabVersionsClient {
  final Uri _base;
  final Map<String, String> _headers;
  final Dio _dio;

  HomelabVersionsClient._(this._base, this._headers, this._dio);

  /// Builds a client for the media server at [serverBaseUrl], or null when the
  /// address can't be read.
  static HomelabVersionsClient? forServer({
    required String serverBaseUrl,
    required String token,
    Map<String, String>? authHeaders,
    Dio? dio,
  }) {
    final server = Uri.tryParse(serverBaseUrl);
    if (server == null || server.host.isEmpty || token.isEmpty) return null;
    final base = Uri(
      scheme: server.scheme.isEmpty ? 'http' : server.scheme,
      host: server.host,
      port: homelabVersionsPort,
    );
    return HomelabVersionsClient._(
      base,
      authHeaders ?? {'Authorization': 'MediaBrowser Token="$token"'},
      dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 10),
              validateStatus: (_) => true,
            ),
          ),
    );
  }

  Uri _uri(String path, [Map<String, String>? query]) =>
      _base.replace(path: path, queryParameters: query);

  /// Asks for the options once. The API answers "searching" while it is still
  /// looking, and the caller asks again.
  Future<DeviceOptions> fetchOnce({
    required int tmdbId,
    required bool isTv,
  }) async {
    try {
      final res = await _dio.getUri<Object?>(
        _uri('/v1/opcoes', {
          'tmdb': '$tmdbId',
          'tipo': isTv ? 'tv' : 'movie',
          'aparelho': ownDeviceProfile,
        }),
        options: Options(headers: _headers),
      );
      final data = res.data;
      if (res.statusCode != 200 || data is! Map<String, dynamic>) {
        return DeviceOptions.failed;
      }
      return DeviceOptions.fromJson(data);
    } catch (e) {
      debugPrint('homelab-versoes: $e');
      return DeviceOptions.failed;
    }
  }

  /// Asks until the API has an answer, for at most [timeout].
  Stream<DeviceOptions> watch({
    required int tmdbId,
    required bool isTv,
    Duration interval = const Duration(seconds: 2),
    Duration timeout = const Duration(seconds: 60),
  }) async* {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final options = await fetchOnce(tmdbId: tmdbId, isTv: isTv);
      yield options;
      if (options.state != DeviceOptionsState.searching) return;
      if (DateTime.now().isAfter(deadline)) {
        yield DeviceOptions.failed;
        return;
      }
      await Future<void>.delayed(interval);
    }
  }

  /// Stores the choice so the homelab keeps those versions once the request
  /// lands. Best effort: a failure never blocks the request itself.
  Future<bool> reserve({
    required int tmdbId,
    required bool isTv,
    required List<String> profiles,
    String? pinned,
  }) async {
    try {
      final res = await _dio.postUri<Object?>(
        _uri('/v1/reserva'),
        data: {
          'tmdb': tmdbId,
          'tipo': isTv ? 'tv' : 'movie',
          'perfis': profiles,
          'fixar': pinned,
        },
        options: Options(
          headers: _headers,
          contentType: Headers.jsonContentType,
        ),
      );
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('homelab-versoes reserva: $e');
      return false;
    }
  }

  void close() => _dio.close();
}
