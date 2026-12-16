import 'dart:async';

import 'package:flutter/material.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../util/ambient_motion.dart';
import '../../../util/image_fetch_priority.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/image_source.dart';

/// How long a focused card shows its own art before the first still, and how
/// long each still then stays.
const kPeekStillFirstDelay = Duration(milliseconds: 1400);
const kPeekStillEvery = Duration(milliseconds: 2600);
const _kPeekStillFade = Duration(milliseconds: 600);

/// The item whose backdrops a card's stills come from: an episode or season
/// borrows its series' backdrops. Seerr and other outside items have none on
/// the server.
String? peekStillsTargetId(AggregatedItem item) {
  if (item.serverId == 'seerr') return null;
  switch (item.type) {
    case 'Episode':
    case 'Season':
      return item.seriesId;
    case 'Movie':
    case 'Series':
      return item.id;
    default:
      return null;
  }
}

/// Picks up to [max] textless backdrops out of a RemoteImages answer, best
/// voted first. Backdrops with a language carry a title or a tagline, which
/// would repeat the card's own label. Only TheMovieDb's are trusted: other
/// providers (Fanart.tv) leave the language empty on art with the title
/// printed on it, as "A Different Man" showed.
List<String> pickTextlessStills(List<dynamic> images, {int max = 5}) {
  final candidates = <Map<String, dynamic>>[];
  for (final entry in images) {
    if (entry is! Map) continue;
    final image = entry.cast<String, dynamic>();
    final language = image['Language'];
    if (language is String && language.isNotEmpty) continue;
    final provider = image['ProviderName'];
    if (provider is String &&
        provider.isNotEmpty &&
        provider != 'TheMovieDb') {
      continue;
    }
    final url = (image['ThumbnailUrl'] ?? image['Url'])?.toString();
    if (url == null || url.isEmpty) continue;
    candidates.add(image);
  }
  num voteCount(Map<String, dynamic> m) => (m['VoteCount'] as num?) ?? 0;
  num rating(Map<String, dynamic> m) => (m['CommunityRating'] as num?) ?? 0;
  candidates.sort((a, b) {
    final byVotes = voteCount(b).compareTo(voteCount(a));
    return byVotes != 0 ? byVotes : rating(b).compareTo(rating(a));
  });
  final seen = <String>{};
  final out = <String>[];
  for (final image in candidates) {
    final url = (image['ThumbnailUrl'] ?? image['Url']).toString();
    if (!seen.add(url)) continue;
    out.add(url);
    if (out.length >= max) break;
  }
  return out;
}

/// Remembers each title's stills for the session, so going back to a card
/// doesn't ask the server again. Failures cache as empty.
/// The decode width every peek still is painted and precached at.
const kPeekStillDecodeWidth = 960;

/// The image a peek still paints from, bounded to [width]. Warm-ups must use
/// this rather than a bare `NetworkImage`: that decodes the original (often a
/// 4K backdrop, ~33 MB of pixels) as a separate cache entry the still never
/// paints, and a few of those crowd every poster out of the image cache.
ImageProvider peekStillProvider(
  String url, [
  int width = kPeekStillDecodeWidth,
]) => ArtworkDecode.provider(
  url,
  width: width,
  headers: artworkFetchHeaders(url, ImageFetchPriority.normal),
);

class PeekStillsCache {
  PeekStillsCache._();
  static final instance = PeekStillsCache._();

  static const _maxEntries = 200;
  final _entries = <String, Future<List<String>>>{};

  Future<List<String>> load(MediaServerClient client, String itemId) {
    final key = '${client.baseUrl}|$itemId';
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }
    final future = client.adminItemsApi
        .getRemoteImages(
          itemId,
          imageType: ImageType.backdrop,
          includeAllLanguages: true,
        )
        .then(
          (result) => pickTextlessStills(result['Images'] as List? ?? const []),
        )
        .catchError((Object _) => const <String>[]);
    _entries[key] = future;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return future;
  }

  @visibleForTesting
  void clear() => _entries.clear();
}

/// Crossfades a focused card through its title's stills, with a slow push-in
/// on each. Draws nothing until the first still has loaded, so the card's
/// own art shows meanwhile. [onStill] reports the still on screen, which the
/// details drawer keeps when it opens.
class PeekStillsLayer extends StatefulWidget {
  const PeekStillsLayer({
    super.key,
    required this.client,
    required this.itemId,
    this.onStill,
    this.maxDecodeWidth = kPeekStillDecodeWidth,
    this.firstDelay = kPeekStillFirstDelay,
    this.every = kPeekStillEvery,
    this.cycle = true,
    this.overStill,
  });

  final MediaServerClient client;
  final String itemId;
  final ValueChanged<String?>? onStill;
  final int maxDecodeWidth;

  /// Fork (Home F): a card nobody is on (a featured card, a breathing
  /// poster) passes its scenes more slowly than a focused one.
  final Duration firstDelay;
  final Duration every;

  /// Fork (Home F): false holds the first still, without the push-in, for a
  /// card that lies open in a row but isn't one of the few that move.
  final bool cycle;

  /// Fork (Home F): drawn over the still only once a still is on screen, so
  /// a title's logo never lands on art that may already carry its name.
  final Widget? overStill;

  @override
  State<PeekStillsLayer> createState() => _PeekStillsLayerState();
}

class _PeekStillsLayerState extends State<PeekStillsLayer> {
  List<String> _stills = const [];
  int _index = -1;
  Timer? _timer;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    AmbientMotion.held.addListener(_onHeldChanged);
    _start();
  }

  /// Fork (Mac consumption): holds the current scene while the window is in
  /// the background and moves on a full turn after it comes back.
  void _onHeldChanged() {
    if (!mounted) return;
    if (AmbientMotion.held.value) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null || _stills.isEmpty) return;
    if (_index >= 0 && !(widget.cycle && _stills.length > 1)) return;
    final generation = _generation;
    _timer = Timer(
      _index < 0 ? widget.firstDelay : widget.every,
      () => _advance(generation),
    );
  }

  @override
  void didUpdateWidget(PeekStillsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemId != widget.itemId ||
        oldWidget.client.baseUrl != widget.client.baseUrl) {
      _start();
    }
  }

  void _start() {
    _timer?.cancel();
    final generation = ++_generation;
    _stills = const [];
    _index = -1;
    PeekStillsCache.instance.load(widget.client, widget.itemId).then((stills) {
      if (!mounted || generation != _generation || stills.isEmpty) return;
      _stills = stills;
      if (AmbientMotion.held.value) return;
      _timer = Timer(widget.firstDelay, () => _advance(generation));
    });
  }

  Future<void> _advance(int generation) async {
    if (!mounted || generation != _generation || _stills.isEmpty) return;
    final next = (_index + 1) % _stills.length;
    final url = _stills[next];
    try {
      await precacheImage(
        peekStillProvider(url, widget.maxDecodeWidth),
        context,
      );
    } catch (_) {
      // A still that fails to load is skipped; the timer moves on.
    }
    if (!mounted || generation != _generation) return;
    setState(() => _index = next);
    widget.onStill?.call(url);
    _timer = null;
    if (widget.cycle && _stills.length > 1 && !AmbientMotion.held.value) {
      _timer = Timer(widget.every, () => _advance(generation));
    }
  }

  @override
  void dispose() {
    AmbientMotion.held.removeListener(_onHeldChanged);
    _timer?.cancel();
    _generation++;
    super.dispose();
  }

  // Painted at the same fixed decode the precache above warmed, so the warm-up
  // is the entry that paints rather than a second decode of the same still.
  Widget _image(String url) => BoundedNetworkImage(
    imageUrl: url,
    fit: BoxFit.cover,
    fadeInDuration: Duration.zero,
    memCacheWidth: widget.maxDecodeWidth,
  );

  @override
  Widget build(BuildContext context) {
    final url = _index >= 0 ? _stills[_index] : null;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: _kPeekStillFade,
        child: url == null
            ? const SizedBox.expand(key: ValueKey('no-still'))
            : Stack(
                key: ValueKey(url),
                fit: StackFit.expand,
                children: [
                  if (widget.cycle)
                    _PushIn(
                      duration: widget.every + _kPeekStillFade * 2,
                      child: _image(url),
                    )
                  else
                    _image(url),
                  ?widget.overStill,
                ],
              ),
      ),
    );
  }
}

/// A slow zoom from 1.0 to 1.06 across a still's time on screen.
///
/// The zoom moves a few points a second, so it steps on a 30 fps timer rather
/// than an animation controller: a controller asks for a frame on every
/// display refresh (120 a second on a ProMotion Mac) and every one of those
/// frames redraws the whole Home, while at this speed each 30 fps step is a
/// fraction of a pixel and looks the same.
class _PushIn extends StatefulWidget {
  const _PushIn({required this.child, required this.duration});
  final Widget child;
  final Duration duration;

  @override
  State<_PushIn> createState() => _PushInState();
}

class _PushInState extends State<_PushIn> {
  static const _step = Duration(milliseconds: 33);
  static const _end = 1.06;

  final _clock = Stopwatch();
  final _scale = ValueNotifier<double>(1.0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    AmbientMotion.held.addListener(_onHeldChanged);
    _onHeldChanged();
  }

  void _onHeldChanged() {
    if (AmbientMotion.held.value) {
      _clock.stop();
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null && _scale.value < _end) {
      _clock.start();
      _timer = Timer.periodic(_step, (_) => _tick());
    }
  }

  void _tick() {
    final total = widget.duration.inMicroseconds;
    final t = total <= 0
        ? 1.0
        : (_clock.elapsedMicroseconds / total).clamp(0.0, 1.0);
    _scale.value = 1.0 + (_end - 1.0) * Curves.easeOut.transform(t);
    if (t >= 1.0) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    AmbientMotion.held.removeListener(_onHeldChanged);
    _timer?.cancel();
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: ValueListenableBuilder<double>(
        valueListenable: _scale,
        child: SizedBox.expand(child: widget.child),
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
      ),
    );
  }
}
