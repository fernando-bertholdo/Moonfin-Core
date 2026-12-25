import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/quality/quality_chips.dart';

List<String> labels(List<QualityChip> c) => [for (final x in c) x.label];

void main() {
  test('4K Dolby Vision Atmos source gives three chips in order', () {
    final source = {
      'MediaStreams': [
        {'Type': 'Video', 'Width': 3840, 'Height': 1600, 'VideoRangeType': 'DOVIWithHDR10', 'Codec': 'hevc'},
        {'Type': 'Audio', 'Codec': 'eac3', 'Profile': 'Dolby Digital Plus + Dolby Atmos', 'Channels': 6, 'IsDefault': true},
      ],
    };
    expect(labels(qualityChipsForSource(source)), ['4K', 'Dolby Vision', 'Atmos']);
  });

  test('SDR stereo 1080p gives only the resolution', () {
    final source = {
      'MediaStreams': [
        {'Type': 'Video', 'Width': 1920, 'Height': 800, 'VideoRange': 'SDR'},
        {'Type': 'Audio', 'Codec': 'aac', 'Channels': 2},
      ],
    };
    expect(labels(qualityChipsForSource(source)), ['1080p']);
  });

  test('default audio track wins over the first one', () {
    final source = {
      'MediaStreams': [
        {'Type': 'Video', 'Width': 1920, 'Height': 1080, 'VideoRangeType': 'HDR10'},
        {'Type': 'Audio', 'Codec': 'aac', 'Channels': 2},
        {'Type': 'Audio', 'Codec': 'truehd', 'Channels': 8, 'IsDefault': true},
      ],
    };
    expect(labels(qualityChipsForSource(source)), ['1080p', 'HDR10', '7.1']);
  });

  test('summary text from the versions API', () {
    expect(labels(qualityChipsFromSummary('2160p · Dolby Vision · Atmos · 18 GB')), ['4K', 'Dolby Vision', 'Atmos']);
    expect(labels(qualityChipsFromSummary('4K HDR10, DD+ 5.1, 12,4 GB')), ['4K', 'HDR10', '5.1']);
    expect(labels(qualityChipsFromSummary('1080p · H.264 · 2.0')), ['1080p']);
    // As the homelab versions API words them today.
    expect(labels(qualityChipsFromSummary('4K HDR10+ · HEVC · 25 GB')), ['4K', 'HDR10+']);
    expect(labels(qualityChipsFromSummary('4K Dolby Vision · HEVC · Blu-ray · Dolby · 12 GB')), ['4K', 'Dolby Vision']);
    expect(labels(qualityChipsFromSummary('4K HDR · HEVC · 18 GB')), ['4K', 'HDR']);
    expect(labels(qualityChipsFromSummary('1080p · H.264 · 6 GB')), ['1080p']);
  });

  test('version facts in plain words', () {
    final f = VersionFacts.of({
      'Size': 19327352832,
      'Bitrate': 21400000,
      'MediaStreams': [
        {'Type': 'Video', 'Width': 3840, 'Height': 2160, 'VideoRangeType': 'HDR10', 'Codec': 'hevc'},
        {'Type': 'Audio', 'Codec': 'eac3', 'Channels': 6, 'Language': 'eng'},
        {'Type': 'Subtitle', 'Language': 'por'},
        {'Type': 'Subtitle', 'Language': 'eng'},
      ],
    });
    expect(f.picture, '4K · HDR10 · HEVC');
    expect(f.sound, 'Inglês · Dolby Digital Plus · 5.1');
    expect(f.subtitles, 'Português, Inglês');
    expect(f.file, '18,0 GB · 21,4 Mb/s');
  });

  test('named channel layout and subtitle order', () {
    final source = {
      'MediaStreams': [
        {'Type': 'Video', 'Width': 3840, 'Height': 2160, 'VideoRangeType': 'DOVIWithHDR10Plus'},
        {'Type': 'Audio', 'Codec': 'truehd', 'Channels': 8, 'ChannelLayout': '5.1.2', 'Language': 'eng'},
        {'Type': 'Subtitle', 'Language': 'eng'},
        {'Type': 'Subtitle', 'Language': 'bul', 'DisplayTitle': 'Bulgarian - SUBRIP'},
        {'Type': 'Subtitle', 'Language': 'chi'},
        {'Type': 'Subtitle', 'Language': 'cze'},
        {'Type': 'Subtitle', 'Language': 'xyz', 'DisplayTitle': 'Klingon - SUBRIP'},
        {'Type': 'Subtitle', 'Language': 'por'},
      ],
    };
    expect(labels(qualityChipsForSource(source)), ['4K', 'Dolby Vision', '5.1.2']);
    final f = VersionFacts.of(source);
    expect(f.sound, 'Inglês · Dolby TrueHD · 5.1.2');
    expect(f.subtitles, 'Português, Inglês, Búlgaro, Chinês, +2');
  });

  group('ScreenPicture', () {
    const film = [
      QualityChip('4K', QualityChipKind.resolution),
      QualityChip('HDR10+', QualityChipKind.picture),
      QualityChip('Atmos', QualityChipKind.sound),
    ];
    const dv = [QualityChip('Dolby Vision', QualityChipKind.picture)];
    tearDown(() => ScreenPicture.hdrForTests = null);

    test('a screen without HDR gets no HDR chip', () {
      ScreenPicture.hdrForTests = false;
      expect(ScreenPicture.adjust(film).map((c) => c.label), ['4K', 'Atmos']);
      expect(ScreenPicture.adjust(dv), isEmpty);
    });

    test('an HDR screen keeps Dolby Vision and is promised HDR10', () {
      ScreenPicture.hdrForTests = true;
      expect(ScreenPicture.adjust(film).map((c) => c.label), ['4K', 'HDR10', 'Atmos']);
      expect(ScreenPicture.adjust(dv).single.label, 'Dolby Vision');
    });

    test('unknown screen leaves the chips alone', () {
      expect(ScreenPicture.adjust(film), film);
    });
  });
}
