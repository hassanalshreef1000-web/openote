// **The committed pieces draw the same ink, where the stroke is.**
//
// Committed ink used to be one `InkPainter` drawing one path per stroke into one
// layer. It is now `CommittedInkLayer`: each stroke drawn as the pieces it was
// solved in, each piece in a layer of its own at the piece's own bounds, so a
// change to one stroke costs that stroke instead of the page.
//
// That is a widget-tree change, and it could go wrong two ways that no existing
// test would catch:
//
//  1. the pieces land somewhere other than where the stroke is (a layer is
//     positioned at the piece's bounds and then translated back - get the sign
//     wrong and the ink slides);
//  2. chunking changes the ink: pieces are solved in ranges, each with its own
//     round caps and two points of overlap, so the union must be the same ink
//     the single path drew - not thicker at the seams, not missing a notch
//     between them.
//
// Both are checked here against the same stroke drawn the old way, on a
// straight line, where the answer is arithmetic.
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

  /// Lit pixels and their bounds, for whatever [build] draws in [width]x[height].
  Future<({int lit, int minX, int maxX, int minY, int maxY})> render(
    WidgetTester t,
    Widget Function() build,
  ) async {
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
                children: [build()],
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump();

    late ({int lit, int minX, int maxX, int minY, int maxY}) out;
    await t.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      final px = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      var minX = 1 << 30, maxX = -1, minY = 1 << 30, maxY = -1, lit = 0;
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
      out = (lit: lit, minX: minX, maxX: maxX, minY: minY, maxY: maxY);
    });
    return out;
  }

  testWidgets('a committed stroke drawn in pieces is the ink one path drew',
      (t) async {
    // The old layer: one path for the whole stroke.
    final one = await render(
      t,
      () => CustomPaint(
        size: const Size(width, height),
        painter: InkPainter([straight()], autoColor: const Color(0xFF000000)),
      ),
    );
    // The new layer: one layer per piece.
    final pieces = await render(
      t,
      () => CommittedInkLayer(
        strokes: [straight()],
        autoColor: const Color(0xFF000000),
        documentRects: const <Rect>[],
        overDocument: null,
      ),
    );

    expect(one.lit, greaterThan(0), reason: 'the one-path stroke painted nothing');
    expect(pieces.lit, greaterThan(0), reason: 'the piece layers painted nothing');

    // Where the stroke is: it starts at x = 20, is 400 points long and its ink
    // is 3 wide, so the ink starts at 20 and ends at 420, centred on y = 150.
    for (final r in [one, pieces]) {
      expect(r.minX, closeTo(20, 3), reason: 'ink starts at x=${r.minX}, not 20');
      expect(r.maxX, closeTo(420, 4), reason: 'ink ends at x=${r.maxX}, not 420');
      expect(r.minY, closeTo(y - 1, 4), reason: 'ink is at y=${r.minY}, not $y');
      expect(r.maxY, closeTo(y + 1, 4), reason: 'ink is at y=${r.maxY}, not $y');
    }

    // The same ink, not merely similar: the pieces overlap by two points and
    // carry their own round caps, so the union can differ at the seams by an
    // antialiased fringe and nothing more.
    final delta = (pieces.lit - one.lit).abs() / one.lit;
    expect(delta, lessThan(0.02),
        reason: 'the piece layers lit ${pieces.lit} pixels against '
            '${one.lit} for one path - ${(delta * 100).toStringAsFixed(1)}% '
            'apart, which is a change in the ink and not a seam');
  });

  testWidgets('a long stroke really is drawn in more than one piece',
      (t) async {
    // Guards the premise of the test above and of the cost measurement: if the
    // chunking silently stopped happening (a threshold, a `_chunkable` change),
    // the ink would still be right and the layers would silently be one again.
    final s = straight();
    final pieces = InkPainter.debugCommittedPieces(s);
    expect(pieces.length, greaterThan(5),
        reason: '400 points should be drawn in ${400 ~/ 32} pieces, not '
            '${pieces.length}');

    // A short stroke stays one layer: a page of short marks must not become a
    // page of hundreds of tiny layers.
    final short = Stroke(
      tool: 'pen',
      colorHex: '#000000',
      size: 3,
      x: [for (var i = 0; i < 20; i++) 20.0 + i],
      y: List<double>.filled(20, 40),
      p: List<double>.filled(20, 0.5),
      t: [for (var i = 0; i < 20; i++) i * 8],
    );
    expect(InkPainter.debugCommittedPieces(short).length, 1);
  });

  testWidgets('a highlighter is not chunked', (t) async {
    // Multiply blending darkens where pieces overlap, so a highlighter has to
    // stay one path - the same rule the wet cache follows.
    final hl = Stroke(
      tool: 'highlighter',
      colorHex: '#FFEB3B',
      size: 3,
      x: [for (var i = 0; i < points; i++) 20.0 + i],
      y: List<double>.filled(points, y),
      p: List<double>.filled(points, 0.5),
      t: [for (var i = 0; i < points; i++) i * 8],
    );
    expect(InkPainter.debugCommittedPieces(hl).length, 1);
  });

  testWidgets('a page carrying a highlighter is drawn exactly as before',
      (t) async {
    // A highlighter blends with the ink under it, and a layer of its own would
    // cut it off from that ink: it would stop darkening the writing and start
    // covering it. So a page with blended ink keeps the single layer, and this
    // pins that it is the same ink to the pixel.
    Stroke highlighter() => Stroke(
          tool: 'highlighter',
          colorHex: '#FFEB3B',
          size: 3,
          x: [for (var i = 0; i < 200; i++) 40.0 + i],
          y: List<double>.filled(200, y),
          p: List<double>.filled(200, 0.5),
          t: [for (var i = 0; i < 200; i++) i * 8],
        );
    Stroke pen() => Stroke(
          tool: 'pen',
          colorHex: '#000000',
          size: 3,
          x: [for (var i = 0; i < 200; i++) 40.0 + i],
          y: List<double>.filled(200, y),
          p: List<double>.filled(200, 0.5),
          t: [for (var i = 0; i < 200; i++) i * 8],
        );

    final before = await render(
      t,
      () => CustomPaint(
        size: const Size(width, height),
        painter: InkPainter([pen(), highlighter()],
            autoColor: const Color(0xFF000000)),
      ),
    );
    final now = await render(
      t,
      () => CommittedInkLayer(
        strokes: [pen(), highlighter()],
        autoColor: const Color(0xFF000000),
        documentRects: const <Rect>[],
        overDocument: null,
      ),
    );
    expect(now.lit, before.lit,
        reason: 'a page with a highlighter lit ${now.lit} pixels against '
            '${before.lit} before - it is not being drawn the same way');
    expect((now.minX, now.maxX, now.minY, now.maxY),
        (before.minX, before.maxX, before.minY, before.maxY));
  });
}
