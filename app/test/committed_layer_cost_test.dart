// **What a committed frame costs: one path, or one layer per piece.**
//
// The committed layer used to draw one path per stroke into one layer. That
// layer is cached, so drawing costs nothing - but anything that invalidates it
// pays for the WHOLE page, and a stroke that has just been committed is solved
// from scratch at the same moment the pen lifts. `CommittedInkLayer` draws each
// stroke as the pieces it was solved in, each piece in a layer of its own, so a
// change costs the stroke that changed.
//
// This measures the frame that has to raster ink for the first time - a pen-up -
// on a PHONE-SIZED VIEWPORT and a page-sized stroke, because that is the thing
// being asked about: a page in the hand, not a canvas the size of a wall. (An
// earlier version of this measurement sized the canvas to the stroke's full
// synthetic width, which the test surface then clipped to the screen, so it was
// measuring a corner of the frame and not the frame.)
//
// It prints, because a CI runner's milliseconds are not a promise; the
// comparison, measured in the same frame shape on the same machine, is. Each
// variant is measured twice and the second number reported: the first frame in a
// test process pays for the process, not for the ink.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

/// A page in the hand, which is the viewport this is about.
const Size viewport = Size(800, 1200);

/// One continuous scribble filling the page, [points] samples along it.
Stroke pageStroke(int points) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < points; k++) 80.0 + 640.0 * (0.5 + 0.5 * _sin(k / 90))],
      y: [for (var k = 0; k < points; k++) 80.0 + 1040.0 * k / (points - 1)],
      p: List<double>.filled(points, 0.5),
      t: [for (var k = 0; k < points; k++) k * 8],
    );

/// A short mark, the shape a lecture page is made of.
Stroke shortStroke(int i) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < 40; k++) 60.0 + (i % 10) * 70 + k * 0.8],
      y: [for (var k = 0; k < 40; k++) 60.0 + (i ~/ 10) * 50 + 8 * _sin(k / 3)],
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

/// Rasterise [child] in the viewport and return the microseconds the frame took,
/// paint included. A fresh widget tree each call, so nothing is cached between
/// the two variants - this is the frame that draws the ink for the first time.
Future<int> frameMicros(WidgetTester t, Widget Function() child) async {
  final key = GlobalKey();
  var us = 0;
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: viewport.width,
            height: viewport.height,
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

Widget onePath(List<Stroke> strokes) => CustomPaint(
      size: viewport,
      painter: InkPainter(strokes, autoColor: const Color(0xFF000000)),
    );

Widget pieceLayers(List<Stroke> strokes) => CommittedInkLayer(
      strokes: strokes,
      autoColor: const Color(0xFF000000),
      documentRects: const <Rect>[],
      overDocument: null,
    );

/// Both variants, twice each, the second number reported.
Future<void> compare(WidgetTester t, String what, List<Stroke> Function() strokes,
    {bool chunked = true}) async {
  InkPainter.outlineSolves = 0;
  await frameMicros(t, () => onePath(strokes()));
  final oldUs = await frameMicros(t, () => onePath(strokes()));
  final oldSolves = InkPainter.outlineSolves;

  InkPainter.outlineSolves = 0;
  final pieces = chunked ? InkPainter.committedPieces(strokes().first).length : 0;
  await frameMicros(t, () => pieceLayers(strokes()));
  final newUs = await frameMicros(t, () => pieceLayers(strokes()));
  final newSolves = InkPainter.outlineSolves;

  report('$what, committed frame one path', oldUs,
      solves: oldSolves, strokes: strokes().length);
  report('$what, committed frame piece layers', newUs,
      solves: newSolves, pieces: pieces, strokes: strokes().length);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('one long stroke on a page: the committed frame, both ways',
      (t) async {
    for (final n in [500, 2000, 5000, 10000]) {
      await compare(t, '$n points', () => [pageStroke(n)]);
    }
  });

  testWidgets('a page of short marks: the same frame, both ways', (t) async {
    for (final count in [50, 200]) {
      await compare(t, '$count short strokes',
          () => [for (var i = 0; i < count; i++) shortStroke(i)],
          chunked: false);
    }
  });
}
