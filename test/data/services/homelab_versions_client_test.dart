import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/versoes/homelab_versions_client.dart';

void main() {
  test('parses the options the homelab sends', () {
    final options = DeviceOptions.fromJson({
      'estado': 'pronto',
      'perfis': [
        {
          'id': 'geral',
          'nome': 'Mac e iPhone',
          'padrao': true,
          'opcao': {
            'id': 'abdbcf9c64',
            'nota': 'Ótima qualidade',
            'resumo': '4K HDR10+ · HEVC · 13 GB',
            'pronta': false,
          },
          'igual_a': null,
        },
        {
          'id': 'samsung-q7',
          'nome': 'TV Samsung',
          'padrao': false,
          'opcao': {
            'id': '3ccccb741e',
            'nota': 'x',
            'resumo': 'y',
            'pronta': true,
          },
          'igual_a': 'geral',
        },
        {'id': 'roku', 'nome': 'TV Sony (Roku)', 'opcao': null},
        {'nome': 'sem id'},
      ],
      'versoes': [
        {
          'id': 'v1',
          'resumo': 'CAM',
          'nota': 'Versão de cinema',
          'nao_recomendada': true,
        },
      ],
      'aviso':
          'Algumas versões ainda não estão prontas no debrid: pode demorar.',
    });
    expect(options.state, DeviceOptionsState.ready);
    expect(options.profiles.map((p) => p.id), ['geral', 'samsung-q7', 'roku']);
    expect(options.profiles.first.isDefault, isTrue);
    expect(options.profiles.first.option!.summary, '4K HDR10+ · HEVC · 13 GB');
    expect(options.profiles[1].sameAs, 'geral');
    expect(options.profiles[2].option, isNull);
    expect(options.versions.single.notRecommended, isTrue);
    expect(options.notice, contains('pode demorar'));
  });

  test('a series answer has no profiles and a notice', () {
    final options = DeviceOptions.fromJson({
      'estado': 'pronto',
      'perfis': [],
      'versoes': [],
      'aviso': 'Séries escolhem a melhor versão na hora de assistir, conforme o aparelho.',
    });
    expect(options.profiles, isEmpty);
    expect(options.notice, isNotNull);
  });

  test('searching and unknown states', () {
    expect(
      DeviceOptions.fromJson({'estado': 'buscando'}).state,
      DeviceOptionsState.searching,
    );
    expect(
      DeviceOptions.fromJson({'estado': 'erro'}).state,
      DeviceOptionsState.failed,
    );
  });

  test('the API sits on the media server host at its own port', () {
    final client = HomelabVersionsClient.forServer(
      serverBaseUrl: 'http://100.74.107.90:8096',
      token: 't',
    );
    expect(client, isNotNull);
    expect(
      HomelabVersionsClient.forServer(serverBaseUrl: 'x', token: ''),
      isNull,
    );
  });
}
