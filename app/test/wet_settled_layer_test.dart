// **The settled pieces land where the stroke is.**
//
// The settled ink used to be one path in one layer; it is now one small layer
// per baked piece, positioned at the piece's own bounds, so that a bake costs
// the piece instead of the whole stroke (measured: 66.8 ms to re-rasterise a
// 10,000-point settled path, redone every 32 points).
//
// That is a widget-tree change, and the pixel tests next door only exercise the
// committed layer, so this checks the thing that could go wrong silently: that
// the pieces are DRAWN WHERE THEY BELONG. A straight stroke makes the answer
// checkable - the settled range is points 0..baked, so the ink has to start at
// the stroke's first point, end near the last baked one, and be absent past it.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

void main() {
  const width = 500.0, height = 300.0;
  const points = 400;
  const y = 150.0;

  Stroke straight() => Stroke(
        tool: 'pen',
        colorHex: '#000000',
        size: 3,
        x: [for (var i = 0; i < points; i++) 20.0 + i],
        y: List<double>.filled(points, y),
        p: List<double>.filled(points, 0.5),
        t: [for (var i = 0; i < points; i++) i * 8],
      );

  testWidgets('the settled pieces are drawn over the stroke they came from',
      (t) async {
    final stroke = straight();
    final cache = InkPainter.cacheFor(stroke);
    // Bake everything that is settled: `bake` stops a tail short of the end,
    // which is the live end's job.
    cache.bake(stroke);
    expect(cache.pieces, isNotEmpty,
        reason: 'a 400-point stroke has settled pieces to draw');

    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  WetSettledLayer(
                    stroke: stroke,
                    cache: cache,
                    autoColor: const Color(0xFF000000),
                    documentRects: const <Rect>[],
                    overDocument: null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump();

    late int minX, maxX, minY, maxY, lit;
    await t.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      final px = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      minX = 1 << 30;
      maxX = -1;
      minY = 1 << 30;
      maxY = -1;
      lit = 0;
      for (var yy = 0; yy < height.round(); yy++) {
        for (var xx = 0; xx < width.round(); xx++) {
          if (px[(yy * width.round() + xx) * 4 + 3] <= 8) continue;
          lit++;
          if (xx < minX) minX = xx;
          if (xx > maxX) maxX = xx;
          if (yy < minY) minY = yy;
          if (yy > maxY) maxY = yy;
        }
      }
    });

    expect(lit, greaterThan(0), reason: 'the settled pieces painted nothing');
    // The stroke starts at x = 20 and its ink is 3 wide, so the ink starts
    // there; the settled range ends `baked` points in, a tail short of 420.
    expect(minX, closeTo(20, 3),
        reason: 'the ink starts at x=$minX, and the stroke starts at 20 - the '
            'pieces are not where the stroke is');
    expect(maxX, inInclusiveRange(380, 412),
        reason: 'the ink ends at x=$maxX, and the settled range stops a tail '
            'short of the stroke end at 420');
    expect(minY, closeTo(y - 1, 4), reason: 'the ink is at y=$minY, not $y');
    expect(maxY, closeTo(y + 1, 4), reason: 'the ink is at y=$maxY, not $y');
  });
}
