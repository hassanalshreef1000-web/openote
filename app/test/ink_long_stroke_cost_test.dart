// **One long stroke: where the frame goes.**
//
// Reported: *"Also the phone lags now"*, and then, asked which page, *"No it is
// drawn as one stroke if I am not mistaken"* - one continuous scribble, drawn
// for a long time and then erased through. So the page is not thousands of
// strokes; it is one stroke carrying a very large number of points.
//
// This measures that shape and nothing else:
//
//  1. the point count of a long continuous stroke, and the cost of solving its
//     outline once, cold (no outline yet) and warm (cached);
//  2. the per-sample cost of drawing it live, at increasing point counts - the
//     wet path the app actually uses (`WetOutlineCache`, solved in chunks);
//  3. the cost of one erase sample through it, and of painting the pieces it
//     leaves, as cuts accumulate;
//  4. whether an unchanged stroke is re-solved on a frame at all.
//
// It prints. A CI runner's milliseconds are not a promise, but the shape of the
// curve - where the cost starts to bend - is the same everywhere, and that is
// what decides the fix.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

/// One continuous scribble of [points] samples, about a pixel apart.
Stroke longStroke(int points) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < points; k++) 40.0 + k * 0.9],
      y: [for (var k = 0; k < points; k++) 300.0 + 120 * _sin(k / 7)],
      p: [for (var k = 0; k < points; k++) 0.5],
      t: [for (var k = 0; k < points; k++) k * 8],
    );

double _sin(double v) {
  // A cheap sine so the test file needs no extra import.
  var x = v % 6.283185307179586;
  if (x > 3.141592653589793) x -= 6.283185307179586;
  final x2 = x * x;
  return x * (1 - x2 / 6 + x2 * x2 / 120 - x2 * x2 * x2 / 5040);
}

void paintOnce(List<Stroke> strokes) {
  final width = 40.0 + strokes.fold<double>(0, (a, s) => a + 0.9 * s.x.length) + 200;
  const height = 800.0;
  final size = Size(width, height);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  InkPainter(strokes, autoColor: const Color(0xFF000000)).paint(canvas, size);
  recorder.endRecording().dispose();
}

void report(String what, int micros, {int solves = 0, int pieces = 0, int points = 0}) {
  // ignore: avoid_print
  print('LONG $what: ${(micros / 1000).toStringAsFixed(1)}ms'
      '${solves > 0 ? ' solves=$solves' : ''}'
      '${pieces > 0 ? ' pieces=$pieces' : ''}'
      '${points > 0 ? ' points=$points' : ''}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one long stroke: solve, live drawing, cuts, and an unchanged frame', () {
    for (final n in [500, 2000, 5000, 10000]) {
      final s = longStroke(n);

      // 1. The outline, cold and warm.
      InkPainter.outlineSolves = 0;
      var sw = Stopwatch()..start();
      paintOnce([s]);
      sw.stop();
      report('$n points, cold paint', sw.elapsedMicroseconds,
          solves: InkPainter.outlineSolves);
      InkPainter.outlineSolves = 0;
      sw = Stopwatch()..start();
      paintOnce([s]);
      sw.stop();
      report('$n points, warm paint (unchanged stroke)', sw.elapsedMicroseconds,
          solves: InkPainter.outlineSolves);

      // 2. Drawing it live, ten samples at a time, through the wet cache.
      final live = Stroke(
        tool: 'pen',
        colorHex: '#211F1B',
        size: 3,
        x: [for (var k = 0; k < 10; k++) 40.0 + k * 0.9],
        y: [for (var k = 0; k < 10; k++) 300.0 + 120 * _sin(k / 7)],
        p: [for (var k = 0; k < 10; k++) 0.5],
        t: [for (var k = 0; k < 10; k++) k * 8],
      );
      final cache = InkPainter.cacheFor(live);
      var total = 0, worst = 0;
      for (var k = 10; k < n; k += 10) {
        for (var j = k; j < k + 10 && j < n; j++) {
          live.x.add(40.0 + j * 0.9);
          live.y.add(300.0 + 120 * _sin(j / 7));
          live.p.add(0.5);
          live.t.add(j * 8);
        }
        sw = Stopwatch()..start();
        InkPainter.debugWetPaths(live, cache);
        sw.stop();
        total += sw.elapsedMicroseconds;
        if (sw.elapsedMicroseconds > worst) worst = sw.elapsedMicroseconds;
      }
      report('$n points, live drawing total', total);
      report('$n points, live drawing worst sample', worst);

      // 3. One erase sample through it, then the pieces it leaves.
      var strokes = [s];
      for (var cut = 1; cut <= 3; cut++) {
        EraserService.freezeCount = 0;
        InkPainter.outlineSolves = 0;
        sw = Stopwatch()..start();
        final next = <Stroke>[];
        for (final piece in strokes) {
          next.addAll(EraserService.sliceCapsule(piece,
              Offset(40, 240.0 + cut * 40), Offset(40.0 + n * 0.9, 240.0 + cut * 40), 24));
        }
        sw.stop();
        final cutMs = sw.elapsedMicroseconds;
        strokes = next;
        final points = strokes.fold<int>(0, (a, x) => a + x.x.length);
        InkPainter.outlineSolves = 0;
        sw = Stopwatch()..start();
        paintOnce(strokes);
        sw.stop();
        report('$n points, erase sample $cut (freezes=${EraserService.freezeCount})',
            cutMs);
        report('$n points, paint after cut $cut', sw.elapsedMicroseconds,
            solves: InkPainter.outlineSolves, pieces: strokes.length, points: points);
      }
    }
  });
}
