// **Where the time goes on a page with a lot of ink.**
//
// Reported on e7137a0, after the eraser stopped re-solving cut fragments:
// *"Also the phone lags now"*, and then, when asked, *"with this much stroke
// drawn on the canvas"* - so it is not the erase gesture, it is a page carrying
// a lot of ink.
//
// This measures the four things that could be paying for it, in one run, so the
// numbers are comparable rather than remembered:
//
//  * **decode** - what the canvas does to every stroke of a block whenever that
//    block changes, which is every erase sample;
//  * **cold paint** - a block whose strokes have no solved outline yet: the
//    page's ink layer, every outline solved;
//  * **warm paint** - the same block with its outlines cached: the steady-state
//    cost of one frame;
//  * **one erase sample** - the eraser's own work across the whole page, timed
//    twice: once with the geometry still raw (the freeze runs), once with it
//    already frozen (the freeze is skipped). The difference IS the cost the cut
//    added, measured on the same machine in the same run.
//
// It prints, it does not assert a time: a CI runner's milliseconds are not a
// promise, but the ratio between two paths on one runner is.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';

/// A page of handwriting: [strokes] strokes of [points] samples each, spread
/// over a phone page.
List<Stroke> page({int strokes = 2000, int points = 40, double size = 2.5}) => [
      for (var i = 0; i < strokes; i++)
        Stroke(
          tool: 'pen',
          colorHex: '#211F1B',
          size: size,
          x: [
            for (var k = 0; k < points; k++)
              20.0 + (i % 20) * 48 + k * 1.6 + (k.isEven ? 0 : 1.1),
          ],
          y: [
            for (var k = 0; k < points; k++)
              20.0 + (i ~/ 20) * 13 + (k.isEven ? 0 : 2.2),
          ],
          p: [for (var k = 0; k < points; k++) 0.4 + 0.2 * ((k % 5) / 5)],
          t: [for (var k = 0; k < points; k++) k * 8],
        ),
    ];

List<Stroke> frozen(List<Stroke> ss) => [
      for (final s in ss)
        Stroke(
          tool: s.tool,
          colorHex: s.colorHex,
          size: s.size,
          opacity: s.opacity,
          x: s.x,
          y: s.y,
          p: s.p,
          t: s.t,
          strokeStart: s.strokeStart,
          streamlined: true,
        ),
    ];

/// Paint [strokes] into a throwaway picture, the way the page's ink layer does.
void paintOnce(List<Stroke> strokes) {
  const size = Size(1000, 1400);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  InkPainter(strokes, autoColor: const Color(0xFF000000)).paint(canvas, size);
  recorder.endRecording().dispose();
}

void report(String what, int ms, {int solves = 0, int freezes = 0, int cut = 0}) {
  // ignore: avoid_print
  print('COST $what: ${ms}ms'
      '${solves > 0 ? ' solves=$solves' : ''}'
      '${freezes > 0 ? ' freezes=$freezes' : ''}'
      '${cut > 0 ? ' strokesCut=$cut' : ''}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a page with this much ink: decode, solve, paint, erase sample', () {
    final strokes = page();
    final points = strokes.fold<int>(0, (a, s) => a + s.x.length);
    // ignore: avoid_print
    print('COST page: ${strokes.length} strokes, $points points');

    // What the canvas does to the whole block whenever it changes.
    final content = <String, dynamic>{
      kStrokesKey: [for (final s in strokes) s.toJson()],
    };
    var sw = Stopwatch()..start();
    final raw = InkStorage.strokesOf(content);
    final decoded = [
      for (final r in raw) Stroke.fromJson((r as Map).cast<String, dynamic>()),
    ];
    sw.stop();
    report('decode ${decoded.length} strokes', sw.elapsedMilliseconds);

    // Cold: no outline solved yet - this is one repaint of a block that just
    // changed.
    InkPainter.outlineSolves = 0;
    sw = Stopwatch()..start();
    paintOnce(decoded);
    sw.stop();
    report('cold paint', sw.elapsedMilliseconds,
        solves: InkPainter.outlineSolves);

    // Warm: outlines cached - one steady-state frame.
    InkPainter.outlineSolves = 0;
    sw = Stopwatch()..start();
    paintOnce(decoded);
    sw.stop();
    report('warm paint', sw.elapsedMilliseconds,
        solves: InkPainter.outlineSolves);

    // One erase sample across the page, raw geometry: the freeze runs for every
    // stroke the sample actually cuts.
    EraserService.freezeCount = 0;
    var cut = 0;
    sw = Stopwatch()..start();
    for (final s in decoded) {
      final out = EraserService.sliceCapsule(
          s, const Offset(120, 300), const Offset(360, 340), 24);
      if (out.length != 1 || !identical(out.first, s)) cut++;
    }
    sw.stop();
    report('erase sample, raw geometry', sw.elapsedMilliseconds,
        freezes: EraserService.freezeCount, cut: cut);

    // The same sample with the geometry already frozen: no solve, no
    // simulation, only the slice.
    final settled = frozen(decoded);
    EraserService.freezeCount = 0;
    var cut2 = 0;
    sw = Stopwatch()..start();
    for (final s in settled) {
      final out = EraserService.sliceCapsule(
          s, const Offset(120, 300), const Offset(360, 340), 24);
      if (out.length != 1 || !identical(out.first, s)) cut2++;
    }
    sw.stop();
    report('erase sample, frozen geometry', sw.elapsedMilliseconds,
        freezes: EraserService.freezeCount, cut: cut2);

    // And what a cut does to the point count: one stroke, before and after.
    final one = strokes.first;
    final after = EraserService.sliceCapsule(
        one, const Offset(120, 300), const Offset(360, 340), 24);
    // ignore: avoid_print
    print('COST points: one stroke ${one.x.length}, '
        '${after.length} pieces carrying '
        '${after.fold<int>(0, (a, s) => a + s.x.length)} points');
  });
}
