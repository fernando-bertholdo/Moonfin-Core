import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io' show File, FileMode, IOSink, Platform;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Fork (hero exit hitch): an opt-in frame log and Home scroll bench for
/// desktop builds, off unless the app is started with
/// `MOONFIN_HOME_BENCH=/path/to/out.jsonl`.
///
/// When on, every frame's build and raster time goes to that file as one JSON
/// line together with the phase the bench is in and any [mark]s left since the
/// last frame, so a slow frame can be tied to what happened in it. Home reads
/// [enabled] to run its scripted moves out of the hero and back and to treat
/// the window as focused, so a run in the background matches a run in front.
class HomeBench {
  HomeBench._();

  static final String? _path = kIsWeb
      ? null
      : Platform.environment['MOONFIN_HOME_BENCH'];

  static bool get enabled => _path?.isNotEmpty ?? false;

  static final String _off = kIsWeb
      ? ''
      : (Platform.environment['MOONFIN_BENCH_OFF'] ?? '');

  /// Bench-only switch to leave one suspect out of a run
  /// (`MOONFIN_BENCH_OFF=fade,island,...`). Always false outside the bench.
  /// How many times each move is repeated (`MOONFIN_BENCH_N`, default 5).
  static int get cycles => int.tryParse(
        kIsWeb ? '' : (Platform.environment['MOONFIN_BENCH_N'] ?? ''),
      ) ??
      5;

  static bool off(String what) => enabled && _off.split(',').contains(what);

  static String phase = 'idle';
  static final List<String> _marks = [];
  static IOSink? _sink;
  static bool _started = false;
  static final Stopwatch _clock = Stopwatch();

  /// Leaves a note on the next frame. A no-op unless the bench is on.
  static void mark(String what) {
    if (!enabled) return;
    _marks.add('${(Timeline.now / 1000).round()}:$what');
  }

  static void start() {
    if (!enabled || _started) return;
    _started = true;
    _clock.start();
    _sink = File(_path!).openWrite(mode: FileMode.write);
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void line(Map<String, Object?> data) {
    _sink?.writeln(jsonEncode(data));
  }

  static void _onTimings(List<FrameTiming> timings) {
    final sink = _sink;
    if (sink == null) return;
    for (final t in timings) {
      sink.writeln(jsonEncode({
        'f': t.frameNumber,
        'ms': _clock.elapsedMilliseconds,
        // Same monotonic clock as the marks, so a slow frame can be put next
        // to what happened just before it.
        'vs': (t.timestampInMicroseconds(FramePhase.vsyncStart) / 1000).round(),
        'rs': (t.timestampInMicroseconds(FramePhase.rasterStart) / 1000).round(),
        'ph': phase,
        'build': t.buildDuration.inMicroseconds / 1000,
        'raster': t.rasterDuration.inMicroseconds / 1000,
        'total': t.totalSpan.inMicroseconds / 1000,
        if (_marks.isNotEmpty) 'marks': List<String>.of(_marks),
      }));
      _marks.clear();
    }
  }

  static Future<void> finish() async {
    line({'done': true, 'ms': _clock.elapsedMilliseconds});
    await _sink?.flush();
  }
}
