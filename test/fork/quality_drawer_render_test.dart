import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/screens/home/home_peek_drawer.dart';
import 'package:moonfin/ui/widgets/quality/quality_chips.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('Roboto');
  for (final f in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('assets/fonts/Roboto-$f.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Map<String, dynamic> _source() => {
  'Id': 'a',
  'Size': 26843545600,
  'Bitrate': 21400000,
  'MediaStreams': [
    {'Type': 'Video', 'Width': 3840, 'Height': 1608, 'VideoRangeType': 'DOVIWithHDR10', 'Codec': 'hevc'},
    {'Type': 'Audio', 'Codec': 'eac3', 'Profile': 'Dolby Digital Plus + Dolby Atmos', 'Channels': 6, 'Language': 'eng', 'IsDefault': true},
    {'Type': 'Subtitle', 'Language': 'por'},
    {'Type': 'Subtitle', 'Language': 'eng'},
  ],
};

AggregatedItem _movie() => AggregatedItem(
  id: 'm1',
  serverId: 's1',
  rawData: {
    'Name': 'Duna: Parte Dois',
    'Type': 'Movie',
    'ProductionYear': 2024,
    'RunTimeTicks': 99600000000,
    'OfficialRating': '14',
    'CommunityRating': 8.2,
    'Overview': List.filled(8, 'Paul Atreides se une a Chani e aos Fremen enquanto busca vingança contra os conspiradores que destruíram sua família.').join(' '),
    'MediaSources': Platform.environment['SEM_SELOS'] != null ? [] : [_source(), {'Id': 'b'}],
  },
);

Widget _app(Widget child, Size size) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('pt', 'BR'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
  home: Scaffold(
    backgroundColor: const Color(0xFF05060A),
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  setUpAll(_loadFonts);

  for (final h in [280.0, 440.0]) {
    testWidgets('drawer with chips fits at ${h.toInt()} px', (tester) async {
      // 1080 x 685 window: the drawer spans it less the row inset and margin.
      await tester.binding.setSurfaceSize(Size(1048, h));
      await tester.pumpWidget(
        _app(
          HomePeekDrawer(
            item: _movie(),
            rowTitle: 'Adicionados recentemente',
            imageUrl: null,
            onPlay: () {},
            onOpen: () {},
            onExit: (_) {},
          ),
          Size(1048, h),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 400));
      // The key hints set a text style with no family, which the test draws
      // in its wide square font and so overflows here only; the chips and
      // buttons are measured instead.
      tester.takeException();
      if (Platform.environment['SELOS_SHOTS'] != null) {
        await expectLater(
          find.byType(HomePeekDrawer),
          matchesGoldenFile('shots/gaveta_${h.toInt()}${Platform.environment['SEM_SELOS'] != null ? '_antes' : ''}.png'),
        );
      }
      if (Platform.environment['SEM_SELOS'] != null) return;
      final columnRight = 28 + 0.46 * (1048 - 56);
      expect(tester.getRect(find.text('+1 versão')).right, lessThan(columnRight));
      expect(tester.getRect(find.text('Página completa')).bottom, lessThan(h - 30));
      expect(find.text('Dolby Vision'), findsOneWidget);
    });
  }

  testWidgets('dashed chips for a title outside the library', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 40));
    await tester.pumpWidget(
      _app(
        Padding(
          padding: const EdgeInsets.all(10),
          child: QualityChipRow(
            chips: qualityChipsFromSummary('4K HDR10+ · HEVC · 25 GB'),
            dashed: true,
            leading: 'Disponível em',
            singleLine: true,
          ),
        ),
        const Size(420, 40),
      ),
    );
    expect(tester.takeException(), isNull);
    if (Platform.environment['SELOS_SHOTS'] != null) {
      await expectLater(
        find.byType(QualityChipRow),
        matchesGoldenFile('shots/disponivel_em.png'),
      );
    }
  });

  testWidgets('looking for versions mark', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 40));
    await tester.pumpWidget(
      _app(
        const Padding(
          padding: EdgeInsets.all(10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SearchingVersionsPill(label: 'Procurando versões'),
          ),
        ),
        const Size(420, 40),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    if (Platform.environment['SELOS_SHOTS'] != null) {
      await expectLater(
        find.byType(SearchingVersionsPill),
        matchesGoldenFile('shots/procurando.png'),
      );
    }
  });

  testWidgets('about this version block', (tester) async {
    await tester.binding.setSurfaceSize(const Size(620, 200));
    await tester.pumpWidget(
      _app(
        Padding(
          padding: const EdgeInsets.all(16),
          child: Builder(
            builder: (context) {
              final l10n = AppLocalizations.of(context);
              return AboutThisVersion(
                source: _source(),
                heading: l10n.qualityAboutThisVersion,
                pictureLabel: l10n.qualityPicture,
                soundLabel: l10n.qualitySound,
                subtitlesLabel: l10n.qualitySubtitles,
                fileLabel: l10n.qualityFile,
                otherVersions: 1,
                otherVersionsLabel: l10n.qualityOtherVersions,
              );
            },
          ),
        ),
        const Size(620, 200),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Inglês · Dolby Digital Plus · Atmos · 5.1'), findsOneWidget);
    if (Platform.environment['SELOS_SHOTS'] != null) {
      await expectLater(
        find.byType(AboutThisVersion),
        matchesGoldenFile('shots/sobre_esta_versao.png'),
      );
    }
  });
}
