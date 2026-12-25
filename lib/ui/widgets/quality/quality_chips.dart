// Fork only. Short quality chips (resolution, picture, sound) for the version
// this device plays, and dashed ones for the best version a title not yet in
// the library could be requested in.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/repositories/seerr_repository.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/versoes/homelab_versions_client.dart';
import '../../../data/utils/video_range_label.dart';
import '../../../util/platform_detection.dart';

enum QualityChipKind { resolution, picture, sound }

class QualityChip {
  final String label;
  final QualityChipKind kind;

  const QualityChip(this.label, this.kind);

  @override
  bool operator ==(Object other) =>
      other is QualityChip && other.label == label && other.kind == kind;

  @override
  int get hashCode => Object.hash(label, kind);
}

/// What a library title plays here: its chips, and how many other versions
/// the server keeps.
class PlayedQuality {
  final List<QualityChip> chips;
  final int otherVersions;

  const PlayedQuality(this.chips, {this.otherVersions = 0});

  static const empty = PlayedQuality([]);
}

List<Map<String, dynamic>> _streamsOf(Map<String, dynamic>? source) {
  final raw = source?['MediaStreams'];
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((e) => e.cast<String, dynamic>())
      .toList(growable: false);
}

String? _resolutionLabel(Map<String, dynamic> video) {
  final width = video['Width'];
  final height = video['Height'];
  if (width is! int || height is! int || width <= 0 || height <= 0) {
    return null;
  }
  if (width >= 7600 || height >= 4300) return '8K';
  if (width >= 3800 || height >= 2000) return '4K';
  if (width >= 2500 || height >= 1400) return '1440p';
  if (width >= 1800 || height >= 1000) return '1080p';
  if (width >= 1200 || height >= 700) return '720p';
  return null;
}

String? _pictureLabel(Map<String, dynamic> video) {
  final label = videoRangeLabel(video);
  return label == 'SDR' ? null : label;
}

Map<String, dynamic>? _mainAudio(List<Map<String, dynamic>> streams) {
  final audio = streams.where((s) => s['Type'] == 'Audio').toList();
  if (audio.isEmpty) return null;
  return audio.firstWhere(
    (s) => s['IsDefault'] == true,
    orElse: () => audio.first,
  );
}

String? _soundLabel(Map<String, dynamic>? audio) {
  if (audio == null) return null;
  final profile = '${audio['Profile'] ?? ''} ${audio['DisplayTitle'] ?? ''}'
      .toLowerCase();
  if (profile.contains('atmos')) return 'Atmos';
  if (profile.contains('dts:x') || profile.contains('dtsx')) return 'DTS:X';
  final named = (audio['ChannelLayout'] as String?)?.trim() ?? '';
  final m = RegExp(r'^(\d\.\d(?:\.\d)?)').firstMatch(named);
  if (m != null) {
    final layout = m.group(1)!;
    return layout.startsWith('2.') || layout.startsWith('1.') ? null : layout;
  }
  final channels = audio['Channels'];
  if (channels is int) {
    if (channels >= 8) return '7.1';
    if (channels >= 6) return '5.1';
  }
  return null;
}

/// The chips for one version, at most one of each kind, in a fixed order:
/// resolution, picture, sound. Plain SDR and stereo get none.
List<QualityChip> qualityChipsForSource(Map<String, dynamic>? source) {
  final streams = _streamsOf(source);
  final video = streams.where((s) => s['Type'] == 'Video').firstOrNull;
  final res = video == null ? null : _resolutionLabel(video);
  final pic = video == null ? null : _pictureLabel(video);
  final sound = _soundLabel(_mainAudio(streams));
  return [
    if (res != null) QualityChip(res, QualityChipKind.resolution),
    if (pic != null) QualityChip(pic, QualityChipKind.picture),
    if (sound != null) QualityChip(sound, QualityChipKind.sound),
  ];
}

/// The version this app opens by default is the server's first one, so its
/// chips are the ones shown.
PlayedQuality playedQualityFor(AggregatedItem item) {
  final sources = item.mediaSources;
  if (sources.isEmpty) return PlayedQuality.empty;
  return PlayedQuality(
    qualityChipsForSource(sources.first),
    otherVersions: sources.length - 1,
  );
}

/// Reads the chips out of the versions API's ready-made summary line
/// ("2160p · Dolby Vision · Atmos · 18 GB"), whatever its separators.
List<QualityChip> qualityChipsFromSummary(String summary) {
  final text = summary.toLowerCase();
  String? res;
  if (RegExp(r'\b(2160p|4k|uhd)\b').hasMatch(text)) {
    res = '4K';
  } else if (RegExp(r'\b1080[pi]?\b').hasMatch(text)) {
    res = '1080p';
  } else if (RegExp(r'\b720p?\b').hasMatch(text)) {
    res = '720p';
  }
  String? pic;
  if (text.contains('dolby vision') ||
      RegExp(r'\b(dv|dovi)\b').hasMatch(text)) {
    pic = 'Dolby Vision';
  } else if (text.contains('hdr10+') || text.contains('hdr10plus')) {
    pic = 'HDR10+';
  } else if (text.contains('hdr10')) {
    pic = 'HDR10';
  } else if (RegExp(r'\bhdr\b').hasMatch(text)) {
    pic = 'HDR';
  }
  String? sound;
  if (text.contains('atmos')) {
    sound = 'Atmos';
  } else if (text.contains('dts:x') || text.contains('dts-x')) {
    sound = 'DTS:X';
  } else if (text.contains('7.1')) {
    sound = '7.1';
  } else if (text.contains('5.1')) {
    sound = '5.1';
  }
  return [
    if (res != null) QualityChip(res, QualityChipKind.resolution),
    if (pic != null) QualityChip(pic, QualityChipKind.picture),
    if (sound != null) QualityChip(sound, QualityChipKind.sound),
  ];
}

/// What the Mac's screen can show of a picture, so a chip never promises
/// more than it shows. A screen without HDR shows an HDR film as SDR, and
/// HDR10+ is only promised as HDR10 since its dynamic metadata isn't
/// confirmed to reach the screen. Anywhere else the chips are left as they
/// are.
class ScreenPicture {
  ScreenPicture._();

  static const _channel = MethodChannel('moonfin/display_hdr');
  static bool? _hdr;
  static DateTime? _readAt;

  @visibleForTesting
  static set hdrForTests(bool? value) {
    _hdr = value;
    _readAt = value == null ? null : DateTime.now();
  }

  /// Reads the screen the window is on, at most every 30 seconds, since the
  /// window can move to another display.
  static Future<void> refresh() async {
    if (kIsWeb || !PlatformDetection.isMacOS) return;
    final last = _readAt;
    if (last != null && DateTime.now().difference(last).inSeconds < 30) {
      return;
    }
    try {
      final headroom = await _channel.invokeMethod<double>('headroom');
      if (headroom != null) _hdr = headroom > 1.0;
    } catch (_) {}
    _readAt = DateTime.now();
  }

  static const _hdrLabels = {'Dolby Vision', 'HDR10+', 'HDR10', 'HDR', 'HLG'};

  static List<QualityChip> adjust(List<QualityChip> chips) {
    final hdr = _hdr;
    if (hdr == null) return chips;
    return [
      for (final chip in chips)
        if (chip.kind != QualityChipKind.picture)
          chip
        else if (!hdr && _hdrLabels.contains(chip.label))
          ...const <QualityChip>[]
        else if (chip.label == 'HDR10+')
          QualityChip('HDR10', QualityChipKind.picture)
        else
          chip,
    ];
  }
}

/// What the app keeps about titles it has already looked up, so moving back
/// and forth along a row never asks twice.
class QualityLookups {
  QualityLookups._();

  static final _played = <String, Future<PlayedQuality>>{};
  static Future<PlayedQuality> played(AggregatedItem item) {
    if (item.mediaSources.isNotEmpty &&
        item.mediaSources.first['MediaStreams'] is List) {
      return Future.value(playedQualityFor(item));
    }
    final key = '${item.serverId}:${item.id}';
    return _played.putIfAbsent(key, () async {
      try {
        final factory = GetIt.instance<MediaServerClientFactory>();
        final client =
            factory.getClientIfExists(item.serverId) ??
            factory.getActiveClient();
        final raw = await client.itemsApi.getItem(
          item.id,
          fields: 'MediaSources,MediaStreams',
        );
        return playedQualityFor(
          AggregatedItem(id: item.id, serverId: item.serverId, rawData: raw),
        );
      } catch (e) {
        debugPrint('[Moonfin] quality lookup failed: $e');
        _played.remove(key);
        return PlayedQuality.empty;
      }
    });
  }

  /// The chips of the best version a title outside the library could
  /// arrive in, for this kind of device, out of the versions API's answer.
  static List<QualityChip> availableChips(DeviceOptions options) {
    final own =
        options.profiles.where((p) => p.id == ownDeviceProfile).firstOrNull ??
        options.profiles.where((p) => p.isDefault).firstOrNull;
    final summary =
        own?.option?.summary ??
        options.versions.where((v) => !v.notRecommended).firstOrNull?.summary;
    return summary == null ? const [] : qualityChipsFromSummary(summary);
  }

  /// Joins the shared lookup for a title outside the library. The request
  /// sheet joins the same lookup, so asking for the title never starts over.
  /// The caller closes the client once it stops listening.
  static Future<(HomelabVersionsClient, Stream<DeviceOptions>)?>
  watchAvailable({required int tmdbId, required bool isTv}) async {
    try {
      final repo = await GetIt.instance.getAsync<SeerrRepository>();
      final client = repo.homelabVersionsClient();
      if (client == null) return null;
      return (
        client,
        SharedVersionsLookup.watch(client, tmdbId: tmdbId, isTv: isTv),
      );
    } catch (e) {
      debugPrint('[Moonfin] versions lookup unavailable: $e');
      return null;
    }
  }
}

/// A row of quality chips. Filled for a version in the library, dashed for
/// one that could still be requested.
class QualityChipRow extends StatelessWidget {
  const QualityChipRow({
    super.key,
    required this.chips,
    this.dashed = false,
    this.leading,
    this.trailing,
    this.scale = 1.0,
    this.singleLine = false,
  });

  /// Keeps the chips on one line, for a place with a fixed height.
  final bool singleLine;

  final List<QualityChip> chips;
  final bool dashed;
  final String? leading;
  final String? trailing;
  final double scale;

  @override
  Widget build(BuildContext context) {
    if (chips.isEmpty) return const SizedBox.shrink();
    final s = scale;
    final quiet = TextStyle(
      color: Colors.white60,
      fontSize: 12.5 * s,
      fontWeight: FontWeight.w500,
    );
    final children = <Widget>[
      if (leading != null) Text(leading!, style: quiet, maxLines: 1),
      for (final chip in chips)
        _QualityPill(chip: chip, dashed: dashed, scale: s),
      if (trailing != null) Text(trailing!, style: quiet, maxLines: 1),
    ];
    if (singleLine) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: 6 * s),
            children[i],
          ],
        ],
      );
    }
    return Wrap(
      spacing: 6 * s,
      runSpacing: 6 * s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }
}

class _QualityPill extends StatelessWidget {
  const _QualityPill({
    required this.chip,
    required this.dashed,
    required this.scale,
  });

  final QualityChip chip;
  final bool dashed;
  final double scale;

  static const _gold = Color(0xFFE8C46A);

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final isPicture = chip.kind == QualityChipKind.picture;
    final filled = !dashed && chip.kind == QualityChipKind.resolution;
    final color = isPicture ? _gold : Colors.white;
    final text = Text(
      chip.label,
      style: TextStyle(
        color: filled ? const Color(0xFF0E1016) : color,
        fontSize: 11.5 * s,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
        height: 1.1,
      ),
    );
    final padding = EdgeInsets.symmetric(horizontal: 7 * s, vertical: 3 * s);
    final radius = 4 * s;
    if (dashed) {
      return CustomPaint(
        painter: _DashedBorder(
          color: color.withValues(alpha: 0.75),
          radius: radius,
          width: 1.1 * s,
        ),
        child: Padding(padding: padding, child: text),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: filled ? Colors.white.withValues(alpha: 0.92) : null,
        border: filled
            ? null
            : Border.all(color: color.withValues(alpha: 0.7), width: 1.1 * s),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Padding(padding: padding, child: text),
    );
  }
}

class _DashedBorder extends CustomPainter {
  _DashedBorder({
    required this.color,
    required this.radius,
    required this.width,
  });

  final Color color;
  final double radius;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset(width / 2, width / 2) &
              Size(size.width - width, size.height - width),
          Radius.circular(radius),
        ),
      );
    const dash = 3.0;
    const gap = 2.5;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.color != color || old.radius != radius || old.width != width;
}

/// Looks the chips up once the widget appears and shows them when they arrive.
/// Nothing shows while the answer is on its way or when there is none.
class QualityChipsFor extends StatefulWidget {
  const QualityChipsFor({
    super.key,
    required this.item,
    this.scale = 1.0,
    this.availableLabel,
    this.otherVersionsLabel,
    this.delay = const Duration(milliseconds: 600),
    this.padding = EdgeInsets.zero,
    this.singleLine = false,
    this.searchingLabel,
  });

  /// Shown while a title outside the library is being looked up, such as
  /// "Procurando versões". Nothing shows meanwhile when null.
  final String? searchingLabel;

  final bool singleLine;

  /// Space around the chips, left out with them while there are none.
  final EdgeInsets padding;

  final AggregatedItem item;
  final double scale;

  /// Shown before dashed chips, such as "Disponível em".
  final String? availableLabel;

  /// Shown after filled chips when the server keeps more versions.
  final String Function(int count)? otherVersionsLabel;

  /// How long the title must stay before a title outside the library is
  /// looked up, so passing by never asks the server anything.
  final Duration delay;

  @override
  State<QualityChipsFor> createState() => _QualityChipsForState();
}

class _QualityChipsForState extends State<QualityChipsFor> {
  List<QualityChip> _chips = const [];
  bool _dashed = false;
  bool _searching = false;
  int _others = 0;
  Timer? _timer;
  StreamSubscription<DeviceOptions>? _sub;
  HomelabVersionsClient? _client;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(QualityChipsFor old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id ||
        old.item.serverId != widget.item.serverId) {
      _stopLookup();
      setState(() {
        _chips = const [];
        _others = 0;
        _searching = false;
      });
      _start();
    }
  }

  /// Leaving the title lets the shared lookup stop, unless the request sheet
  /// still watches it.
  void _stopLookup() {
    _run++;
    _timer?.cancel();
    _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
  }

  @override
  void dispose() {
    _stopLookup();
    super.dispose();
  }

  /// A title outside the library, by TMDB id, when its versions can be
  /// looked up: movies only (a series' version is picked as it plays), and
  /// only before anyone has asked for it.
  int? _lookupTmdb(AggregatedItem item) {
    if (item.serverId != 'seerr') return null;
    final mediaType =
        item.rawData['SeerrMediaType'] ??
        (item.type == 'Movie' ? 'movie' : null);
    final status = item.rawData['SeerrStatus'];
    if (mediaType != 'movie') return null;
    if (status is int && status > 1) return null;
    return int.tryParse(item.tmdbId ?? '') ?? int.tryParse(item.id);
  }

  void _start() {
    final item = widget.item;
    if (item.serverId == 'seerr') {
      final tmdb = _lookupTmdb(item);
      if (tmdb == null) return;
      final run = _run;
      _timer = Timer(widget.delay, () async {
        if (mounted) setState(() => _searching = true);
        final joined = await QualityLookups.watchAvailable(
          tmdbId: tmdb,
          isTv: false,
        );
        if (joined == null) {
          if (mounted && run == _run) setState(() => _searching = false);
          return;
        }
        if (!mounted || run != _run) {
          joined.$1.close();
          return;
        }
        _client = joined.$1;
        await ScreenPicture.refresh();
        if (!mounted || run != _run) {
          joined.$1.close();
          return;
        }
        _sub = joined.$2.listen((options) {
          if (!mounted || run != _run) return;
          setState(() {
            _searching = options.state == DeviceOptionsState.searching;
            _chips = options.state == DeviceOptionsState.ready
                ? ScreenPicture.adjust(QualityLookups.availableChips(options))
                : const [];
            _dashed = true;
          });
        });
      });
      return;
    }
    const playable = {'Movie', 'Episode', 'Video', 'MusicVideo'};
    if (!playable.contains(item.type)) return;
    ScreenPicture.refresh().then((_) => QualityLookups.played(item)).then((q) {
      if (!mounted || widget.item.id != item.id) return;
      setState(() {
        _chips = ScreenPicture.adjust(q.chips);
        _others = q.otherVersions;
        _dashed = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (_searching && widget.searchingLabel != null) {
      child = Padding(
        key: const ValueKey('searching'),
        padding: widget.padding,
        child: SearchingVersionsPill(
          label: widget.searchingLabel!,
          scale: widget.scale,
        ),
      );
    } else if (_chips.isEmpty) {
      child = const SizedBox.shrink();
    } else {
      child = Padding(
        key: ValueKey('${_chips.length}$_dashed'),
        padding: widget.padding,
        child: QualityChipRow(
          chips: _chips,
          dashed: _dashed,
          scale: widget.scale,
          singleLine: widget.singleLine,
          leading: _dashed ? widget.availableLabel : null,
          trailing: !_dashed && _others > 0
              ? widget.otherVersionsLabel?.call(_others)
              : null,
        ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: child,
    );
  }
}

/// A quiet "looking for versions" mark: the label and three dots that fade
/// in turn, in the chips' own size, so the chips take its place when they
/// arrive.
class SearchingVersionsPill extends StatefulWidget {
  const SearchingVersionsPill({
    super.key,
    required this.label,
    this.scale = 1.0,
  });

  final String label;
  final double scale;

  @override
  State<SearchingVersionsPill> createState() => _SearchingVersionsPillState();
}

class _SearchingVersionsPillState extends State<SearchingVersionsPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    return CustomPaint(
      painter: _DashedBorder(
        color: Colors.white.withValues(alpha: 0.32),
        radius: 4 * s,
        width: 1.1 * s,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.label,
              style: TextStyle(
                color: Colors.white60,
                fontSize: 11.5 * s,
                fontWeight: FontWeight.w600,
                height: 1.1,
              ),
            ),
            SizedBox(width: 5 * s),
            for (var i = 0; i < 3; i++)
              AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) {
                  // Each dot peaks a third of a beat after the one before.
                  final phase = (_pulse.value - i / 3) % 1.0;
                  final t = phase < 0.5 ? phase * 2 : (1 - phase) * 2;
                  return Container(
                    width: 3.5 * s,
                    height: 3.5 * s,
                    margin: EdgeInsets.only(left: i == 0 ? 0 : 3 * s),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.25 + 0.6 * t),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// "Bulgarian - SUBRIP" → "Bulgarian".
String? _plainLanguage(String? displayTitle) {
  if (displayTitle == null) return null;
  final head = displayTitle.split(RegExp(r' - | \(')).first.trim();
  return head.isEmpty ? null : head;
}

const _moreLanguages = {
  'bul': ('Búlgaro', 'Bulgarian'),
  'cze': ('Tcheco', 'Czech'),
  'ces': ('Tcheco', 'Czech'),
  'dan': ('Dinamarquês', 'Danish'),
  'dut': ('Holandês', 'Dutch'),
  'nld': ('Holandês', 'Dutch'),
  'fin': ('Finlandês', 'Finnish'),
  'gre': ('Grego', 'Greek'),
  'ell': ('Grego', 'Greek'),
  'heb': ('Hebraico', 'Hebrew'),
  'hin': ('Hindi', 'Hindi'),
  'hun': ('Húngaro', 'Hungarian'),
  'ind': ('Indonésio', 'Indonesian'),
  'nor': ('Norueguês', 'Norwegian'),
  'nob': ('Norueguês', 'Norwegian'),
  'pol': ('Polonês', 'Polish'),
  'rum': ('Romeno', 'Romanian'),
  'ron': ('Romeno', 'Romanian'),
  'rus': ('Russo', 'Russian'),
  'swe': ('Sueco', 'Swedish'),
  'tha': ('Tailandês', 'Thai'),
  'tur': ('Turco', 'Turkish'),
  'ukr': ('Ucraniano', 'Ukrainian'),
  'vie': ('Vietnamita', 'Vietnamese'),
  'ara': ('Árabe', 'Arabic'),
  'hrv': ('Croata', 'Croatian'),
  'slv': ('Esloveno', 'Slovenian'),
  'slo': ('Eslovaco', 'Slovak'),
  'slk': ('Eslovaco', 'Slovak'),
  'est': ('Estoniano', 'Estonian'),
  'lav': ('Letão', 'Latvian'),
  'lit': ('Lituano', 'Lithuanian'),
  'may': ('Malaio', 'Malay'),
  'msa': ('Malaio', 'Malay'),
  'cat': ('Catalão', 'Catalan'),
  'ice': ('Islandês', 'Icelandic'),
  'isl': ('Islandês', 'Icelandic'),
  'srp': ('Sérvio', 'Serbian'),
  'fil': ('Filipino', 'Filipino'),
  'tam': ('Tâmil', 'Tamil'),
  'tel': ('Telugo', 'Telugu'),
  'per': ('Persa', 'Persian'),
  'fas': ('Persa', 'Persian'),
};

String _languageName(String? code, String? fallback, {required bool pt}) {
  final more = _moreLanguages[code?.toLowerCase()];
  if (more != null) return pt ? more.$1 : more.$2;
  if (!pt) {
    const en = {
      'por': 'Portuguese',
      'pt': 'Portuguese',
      'pob': 'Portuguese',
      'eng': 'English',
      'en': 'English',
      'spa': 'Spanish',
      'es': 'Spanish',
      'fre': 'French',
      'fra': 'French',
      'ger': 'German',
      'deu': 'German',
      'ita': 'Italian',
      'jpn': 'Japanese',
      'kor': 'Korean',
      'chi': 'Chinese',
      'zho': 'Chinese',
    };
    return en[code?.toLowerCase()] ?? fallback ?? code ?? '';
  }
  const names = {
    'por': 'Português',
    'pt': 'Português',
    'pob': 'Português',
    'eng': 'Inglês',
    'en': 'Inglês',
    'spa': 'Espanhol',
    'es': 'Espanhol',
    'fre': 'Francês',
    'fra': 'Francês',
    'ger': 'Alemão',
    'deu': 'Alemão',
    'ita': 'Italiano',
    'jpn': 'Japonês',
    'kor': 'Coreano',
    'chi': 'Chinês',
    'zho': 'Chinês',
  };
  final key = code?.toLowerCase();
  return names[key] ?? fallback ?? code ?? '';
}

String _decimal(double v, bool pt) {
  final t = v.toStringAsFixed(1);
  return pt ? t.replaceAll('.', ',') : t;
}

/// The facts about one version in plain words, for the title page.
class VersionFacts {
  final String? picture;
  final String? sound;
  final String? subtitles;
  final String? file;

  const VersionFacts({this.picture, this.sound, this.subtitles, this.file});

  bool get isEmpty =>
      picture == null && sound == null && subtitles == null && file == null;

  /// [pt] picks Portuguese words for languages and channel layouts.
  factory VersionFacts.of(Map<String, dynamic>? source, {bool pt = true}) {
    final streams = _streamsOf(source);
    final video = streams.where((s) => s['Type'] == 'Video').firstOrNull;
    String? picture;
    if (video != null) {
      final codec = (video['Codec'] as String?)?.toUpperCase();
      picture = [
        _resolutionLabel(video),
        videoRangeLabel(video),
        switch (codec) {
          'HEVC' || 'H265' => 'HEVC',
          'H264' || 'AVC' => 'H.264',
          null => null,
          _ => codec,
        },
      ].whereType<String>().join(' · ');
    }
    final audio = _mainAudio(streams);
    String? sound;
    if (audio != null) {
      final lang = _languageName(audio['Language'] as String?, null, pt: pt);
      final codec = (audio['Codec'] as String?)?.toLowerCase();
      final codecName = switch (codec) {
        'eac3' => 'Dolby Digital Plus',
        'ac3' => 'Dolby Digital',
        'truehd' => 'Dolby TrueHD',
        'aac' => 'AAC',
        'flac' => 'FLAC',
        'opus' => 'Opus',
        null => null,
        _ when codec.startsWith('dts') || codec == 'dca' => 'DTS',
        _ => codec.toUpperCase(),
      };
      final channels = audio['Channels'];
      final named = (audio['ChannelLayout'] as String?)?.trim();
      final layout =
          named != null && named.isNotEmpty && RegExp(r'^\d').hasMatch(named)
          ? named.replaceAll('(side)', '').trim()
          : channels is int
          ? (channels >= 8
                ? '7.1'
                : channels >= 6
                ? '5.1'
                : channels == 2
                ? (pt ? 'estéreo' : 'stereo')
                : channels == 1
                ? 'mono'
                : null)
          : null;
      final atmos = _soundLabel(audio) == 'Atmos' ? 'Atmos' : null;
      sound = [
        if (lang.isNotEmpty) lang,
        codecName,
        atmos,
        layout,
      ].whereType<String>().join(' · ');
      if (sound.isEmpty) sound = null;
    }
    final subs = <String>{};
    for (final s in streams.where((s) => s['Type'] == 'Subtitle')) {
      final name = _languageName(
        s['Language'] as String?,
        _plainLanguage(s['DisplayTitle'] as String?),
        pt: pt,
      );
      if (name.isNotEmpty) subs.add(name);
    }
    // Portuguese first, since it is the one the family looks for.
    final portuguese = pt ? 'Português' : 'Portuguese';
    final ordered = [
      if (subs.contains(portuguese)) portuguese,
      ...subs.where((n) => n != portuguese),
    ];
    final size = source?['Size'];
    final bitrate = source?['Bitrate'];
    String? file;
    final fileParts = <String>[
      if (size is int && size > 0)
        size >= 1024 * 1024 * 1024
            ? '${_decimal(size / (1024 * 1024 * 1024), pt)} GB'
            : '${(size / (1024 * 1024)).round()} MB',
      if (bitrate is int && bitrate > 0)
        '${_decimal(bitrate / 1000000, pt)} Mb/s',
    ];
    if (fileParts.isNotEmpty) file = fileParts.join(' · ');
    return VersionFacts(
      picture: picture == null || picture.isEmpty ? null : picture,
      sound: sound,
      subtitles: ordered.isEmpty
          ? null
          : [
              ...ordered.take(4),
              if (ordered.length > 4) '+${ordered.length - 4}',
            ].join(', '),
      file: file,
    );
  }
}

/// "About this version": the chips of the version that plays here, then one
/// line each for picture, sound, subtitles and file.
class AboutThisVersion extends StatelessWidget {
  const AboutThisVersion({
    super.key,
    required this.source,
    required this.heading,
    required this.pictureLabel,
    required this.soundLabel,
    required this.subtitlesLabel,
    required this.fileLabel,
    this.otherVersions = 0,
    this.otherVersionsLabel,
  });

  final Map<String, dynamic>? source;
  final String heading;
  final String pictureLabel;
  final String soundLabel;
  final String subtitlesLabel;
  final String fileLabel;
  final int otherVersions;
  final String Function(int count)? otherVersionsLabel;

  @override
  Widget build(BuildContext context) {
    final facts = VersionFacts.of(
      source,
      pt: Localizations.localeOf(context).languageCode == 'pt',
    );
    if (facts.isEmpty) return const SizedBox.shrink();
    final chips = ScreenPicture.adjust(qualityChipsForSource(source));
    const labelStyle = TextStyle(
      color: Colors.white54,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );
    const valueStyle = TextStyle(
      color: Colors.white,
      fontSize: 13.5,
      height: 1.3,
    );
    Widget row(String label, String? value) => value == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 92, child: Text(label, style: labelStyle)),
                Expanded(child: Text(value, style: valueStyle)),
              ],
            ),
          );
    return Container(
      constraints: const BoxConstraints(maxWidth: 560),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                heading.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: QualityChipRow(
                  chips: chips,
                  trailing: otherVersions > 0
                      ? otherVersionsLabel?.call(otherVersions)
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          row(pictureLabel, facts.picture),
          row(soundLabel, facts.sound),
          row(subtitlesLabel, facts.subtitles),
          row(fileLabel, facts.file),
        ],
      ),
    );
  }
}
