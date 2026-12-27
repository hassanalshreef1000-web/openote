// **What a committed frame costs: one path, or one layer per piece.**
//
// The committed layer used to draw one path per stroke into one layer. That
// layer is cached, so drawing costs nothing - but anything that invalidates it
// pays for the whole page, and a stroke that has just been committed is solved
// from scratch at the same moment the pen lifts. `CommittedInkLayer` draws each
// stroke as the pieces it was solved in, each piece in a layer of its own, so a
// change costs the stroke that changed.
//
// This measures the frame that has to raster ink for the first time - a pen-up,
// which is the pause on a page carrying one long stroke. It prints, because a CI
// runner's milliseconds are not a promise; the comparison, measured in the same
// frame shape on the same machine, is.
//
// It also measures the case the change could hurt: a page of many short strokes,
// where one layer becomes one layer per mark. If that number is much worse, the
// change is a bad trade for a lecture page whatever it does for one long stroke.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

Stroke longStroke(int points) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < points; k++) 40.0 + k * 0.9],
      y: [for (var k = 0; k < points; k++) 300.0 + 120 * _sin(k / 7)],
      p: [for (var k = 0; k < points; k++) 0.5],
      t: [for (var k = 0; k < points; k++) k * 8],
    );

/// A short mark, the shape a lecture page is made of.
Stroke shortStroke(int i) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < 40; k++) 60.0 + (i % 12) * 60 + k * 0.8],
      y: [for (var k = 0; k < 40; k++) 60.0 + (i ~/ 12) * 40 + 8 * _sin(k / 3)],
      p: List<double>.filled(40, 0.5),
      t: [for (var k = 0; k < 40; k++) k * 8],
    );

double _sin(double v) {
  var x = v % 6.283185307179586;
  if (x > 3.141592653589793) x -= 6.283185307179586;
  final x2 = x * x;
  return x * (1 - x2 / 6 + x2 * x2 / 120 - x2 * x2 * x2 / 5040);
}

void report(String what, int micros, {int solves = 0, int pieces = 0, int strokes = 0}) {
  // ignore: avoid_print
  print('COMMIT $what: ${(micros / 1000).toStringAsFixed(1)}ms'
      '${solves > 0 ? ' solves=$solves' : ''}'
      '${pieces > 0 ? ' pieces=$pieces' : ''}'
      '${strokes > 0 ? ' strokes=$strokes' : ''}');
}

/// Rasterise [child] in a [size]d boundary and return the microseconds the
/// frame took, paint included. A fresh widget tree each call, so nothing is
/// cached between the two variants - this is the frame that draws the ink for
/// the first time.
Future<int> frameMicros(WidgetTester t, Size size, Widget Function() child) async {
  final key = GlobalKey();
  var us = 0;
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [child()],
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pump();
  await t.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final sw = Stopwatch()..start();
    final image = await boundary.toImage();
    await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    sw.stop();
    us = sw.elapsedMicroseconds;
    image.dispose();
  });
  return us;
}

Widget onePath(List<Stroke> strokes, Size size) => CustomPaint(
      size: size,
      painter: InkPainter(strokes, autoColor: const Color(0xFF000000)),
    );

Widget pieceLayers(List<Stroke> strokes) => CommittedInkLayer(
      strokes: strokes,
      autoColor: const Color(0xFF000000),
      documentRects: const <Rect>[],
      overDocument: null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('one long stroke: the committed frame, one path against pieces',
      (t) async {
    for (final n in [500, 2000, 5000, 10000]) {
      final size = Size(40.0 + n * 0.9 + 200, 800);

      // Cold, both of them: the stroke is a fresh object, so its outline is
      // solved in this frame, exactly as a stroke is solved in the frame that
      // commits it.
      InkPainter.outlineSolves = 0;
      final oldUs = await frameMicros(t, size, () => onePath([longStroke(n)], size));
      final oldSolves = InkPainter.outlineSolves;

      InkPainter.outlineSolves = 0;
      final newUs = await frameMicros(t, size, () => pieceLayers([longStroke(n)]));
      final newSolves = InkPainter.outlineSolves;

      report('$n points, committed frame one path', oldUs,
          solves: oldSolves, strokes: 1);
      report('$n points, committed frame piece layers', newUs,
          solves: newSolves, strokes: 1);
    }
  });

  testWidgets('a page of short marks: the same frame, both ways', (t) async {
    const size = Size(800, 1000);
    for (final count in [50, 200]) {
      InkPainter.outlineSolves = 0;
      final oldUs = await frameMicros(
          t, size, () => onePath([for (var i = 0; i < count; i++) shortStroke(i)], size));
      final oldSolves = InkPainter.outlineSolves;

      InkPainter.outlineSolves = 0;
      final newUs = await frameMicros(
          t, size, () => pieceLayers([for (var i = 0; i < count; i++) shortStroke(i)]));
      final newSolves = InkPainter.outlineSolves;

      report('$count short strokes, committed frame one path', oldUs,
          solves: oldSolves, strokes: count);
      report('$count short strokes, committed frame piece layers', newUs,
          solves: newSolves, strokes: count);
    }
  });
}
