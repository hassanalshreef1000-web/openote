/// **Where the frame time goes, when a build is asked to say.**
///
/// The report that started this: handwriting lags on a large PDF, and the code
/// says the cost is the wet stroke's outline being re-solved for the whole
/// stroke on every pen sample. "The code says" is not a measurement, and the
/// same code is what makes writing feel right — so this exists to answer the
/// question with numbers from the machine that lags, in one instrumented build,
/// rather than by guessing at a fix.
///
/// **Off in every build that does not ask for it.** `kPerfProbe` is a
/// compile-time constant, so a normal build carries the call sites and nothing
/// else: [mark] returns null, [done] does nothing, no timings callback is
/// installed and no file is opened. `--dart-define=OPENOTE_PERF=1` turns it on.
///
/// What it records, once per frame:
///
///  * `build` and `raster` from `SchedulerBinding`'s own frame timings — the
///    engine's answer, not ours, so it cannot be an artefact of the measuring.
///  * `wet` — the outline solve for the stroke currently under the pen.
///  * `ink` — painting the committed strokes of the page.
///
/// Every two seconds the roll-up is appended to `perf.log` in the app's support
/// folder, next to the notebook folder, as one line per section with a count,
/// the average and the maximum in milliseconds. A file rather than a readout on
/// screen: it needs no user-visible string in seven languages, it costs no
/// pixels while somebody is writing, and one file is the smallest thing a
/// person can send back.
library;

import 'dart:async';

import 'package:flutter/scheduler.dart';

import 'perf_sink_native.dart'
    if (dart.library.js_interop) 'perf_sink_web.dart' as sink;

/// True only in a build given `--dart-define=OPENOTE_PERF=1`.
const bool kPerfProbe = bool.fromEnvironment('OPENOTE_PERF');

/// A running total for one section.
class _Section {
  int count = 0;
  double totalMs = 0;
  double maxMs = 0;

  void add(double ms) {
    count++;
    totalMs += ms;
    if (ms > maxMs) maxMs = ms;
  }

  void clear() {
    count = 0;
    totalMs = 0;
    maxMs = 0;
  }

  String get line =>
      '$count frames, avg ${(totalMs / count).toStringAsFixed(2)} ms, '
      'max ${maxMs.toStringAsFixed(2)} ms';
}

abstract final class PerfProbe {
  static final Map<String, _Section> _sections = {};
  static Timer? _flush;
  static String? _path;
  static int _frames = 0;
  static final List<String> _lines = [];

  /// Whether this build measures anything at all.
  static bool get enabled => kPerfProbe;

  /// Begin measuring. A no-op unless the build asked for it.
  static void start() {
    if (!kPerfProbe) return;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _flush = Timer.periodic(const Duration(seconds: 2), (_) => _write());
  }

  /// Stop measuring, and stop the two-second flush with it. Only ever called
  /// by a build that started it (the probe is off everywhere else).
  static void stop() {
    _flush?.cancel();
    _flush = null;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _frames++;
      _section('build').add(t.buildDuration.inMicroseconds / 1000);
      _section('raster').add(t.rasterDuration.inMicroseconds / 1000);
    }
  }

  static _Section _section(String name) =>
      _sections.putIfAbsent(name, () => _Section());

  /// Start timing [section], or null when the probe is off — in which case
  /// [done] is handed null and does nothing. Returns a null-typed stopwatch on
  /// purpose: no closure is allocated at the call site, so a normal build pays
  /// one null check per call and nothing else.
  static Stopwatch? mark(String section) {
    if (!kPerfProbe) return null;
    return Stopwatch()..start();
  }

  /// Finish timing what [mark] started.
  static void done(String section, Stopwatch? sw) {
    if (sw == null) return;
    _section(section).add(sw.elapsedMicroseconds / 1000);
  }

  /// Where the log is, for a person who has to find it.
  static String? get logPath => _path;

  static Future<void> _write() async {
    final lines = <String>[];
    if (_frames > 0) lines.add('frames: $_frames');
    for (final e in _sections.entries) {
      if (e.value.count > 0) lines.add('${e.key}: ${e.value.line}');
      e.value.clear();
    }
    if (lines.isEmpty) return;
    _frames = 0;
    final stamp = DateTime.now().toIso8601String();
    _lines.add('[$stamp] ${lines.join(' | ')}');
    final path = _path ??= await sink.openPerfLog();
    if (path == null) {
      _lines.clear();
      return;
    }
    await sink.appendPerfLog(path, '${_lines.join('\n')}\n');
    _lines.clear();
  }
}
