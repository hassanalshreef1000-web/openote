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

/// Rasterise [path] for real and return the microseconds it took.
///
/// The bake numbers above measure solving and path building. A phone also has
/// to RASTERISE what it built, and the settled layer is one path that grows with
/// the stroke and is re-rasterised every time a piece bakes - so this is the
/// measurement that can see the cost of a stroke getting longer. `toImage` plus
/// the byte readback forces the raster; recording alone would not.
Future<int> rasterMicros(ui.Path path, Size size,
    {Offset origin = Offset.zero}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  canvas.translate(-origin.dx, -origin.dy);
  canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF000000)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true);
  final picture = recorder.endRecording();
  final sw = Stopwatch()..start();
  final image = await picture.toImage(size.width.round(), size.height.round());
  await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  sw.stop();
  image.dispose();
  picture.dispose();
  return sw.elapsedMicroseconds;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('what the settled layer costs to rasterise as the stroke grows', () async {
    for (final n in [500, 2000, 5000, 10000]) {
      final live = longStroke(n);
      final cache = InkPainter.cacheFor(live);
      final paths = InkPainter.debugWetPaths(live, cache);
      final settled = paths.isEmpty ? null : paths.first;
      if (settled == null) continue;
      final width = 40.0 + n * 0.9 + 200;
      final size = Size(width, 800);
      // Twice: the first raster warms the path's own caches, the second is the
      // one a repaint pays.
      await rasterMicros(settled, size);
      final us = await rasterMicros(settled, size);
      report('$n points, settled layer raster', us, points: n);
      // **What a bake costs now.** The settled ink is drawn one layer per
      // piece, so a bake rasterises the piece that just baked - this is that
      // piece, not the whole path above. It is the number the change is for.
      final pieces = cache.pieces;
      if (pieces.isNotEmpty) {
        final last = pieces.last;
        final pb = last.getBounds().inflate(1);
        final usPiece = await rasterMicros(last, pb.size, origin: pb.topLeft);
        report('$n points, one baked piece raster', usPiece,
            pieces: pieces.length);
      }
      // And the same stroke as a committed layer: solve is cached by then, so
      // this is the paint plus the raster.
      InkPainter.outlineSolves = 0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, Offset.zero & size);
      final sw = Stopwatch()..start();
      InkPainter([live], autoColor: const Color(0xFF000000)).paint(canvas, size);
      final picture = recorder.endRecording();
      final image =
          await picture.toImage(size.width.round(), size.height.round());
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      sw.stop();
      image.dispose();
      picture.dispose();
      report('$n points, committed layer frame', sw.elapsedMicroseconds,
          solves: InkPainter.outlineSolves);
      // **The same stroke as the committed layer draws it now**: solved in
      // pieces, cold, before any raster. A pen-up pays this once, and the
      // pieces the pen already solved are handed over instead (see
      // [InkPainter.adoptWetPieces]), so this is the worst case.
      InkPainter.outlineSolves = 0;
      final swPieces = Stopwatch()..start();
      final committedPieces = InkPainter.debugCommittedPieces(live);
      swPieces.stop();
      report('$n points, committed pieces solved', swPieces.elapsedMicroseconds,
          solves: InkPainter.outlineSolves, pieces: committedPieces.length);
    }
  });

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
