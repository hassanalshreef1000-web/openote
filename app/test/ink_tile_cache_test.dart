// **The committed ink is a picture of itself, and a pen lift only touches the
// tiles the new stroke reaches.**
//
// The reported symptom is in `ink_tile_cache.dart`: lag that grows with the
// strokes already on the page. This holds the two things the cache promises,
// by counting work rather than by timing it — a CI runner's milliseconds move
// with the weather, but "how many tiles did one commit rebuild" does not.
//
// It also holds the one thing that could go wrong quietly: a highlighter baked
// into the same plane as the pen strokes would be composited with srcOver and
// stop multiplying the page underneath, so a highlight over a PDF would turn
// into a flat wash of colour. The pixel test below is what catches that.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/canvas/ink_tile_cache.dart';
import 'package:openote/model/models.dart';

Stroke stroke(double x, double y, {double len = 40, String tool = 'pen'}) =>
    Stroke(
      tool: tool,
      colorHex: '#000000',
      size: 6,
      opacity: 1,
      x: [x, x + len / 2, x + len],
      y: [y, y, y],
      p: const [1, 1, 1],
      t: const [0, 8, 16],
    );

InkPainter style() => InkPainter(const <Stroke>[],
    autoColor: const Color(0xFF000000));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one commit rebuilds the tiles it touches and no others', () {
    final cache = InkTileCache(tilePx: 256);
    addTearDown(cache.dispose);
    final page = [
      for (var i = 0; i < 400; i++) stroke(20.0 + (i % 20) * 40, 20.0 + (i ~/ 20) * 60)
    ];

    // The page as it is drawn the first time.
    cache.ensureVisible(const Rect.fromLTWH(0, 0, 800, 1200), page, style());
    expect(cache.debugBakes, greaterThan(0));
    expect(cache.cachedTiles, lessThanOrEqualTo(400));

    // A new stroke, on a tile that is already built.
    final before = cache.debugBakes;
    final fresh = stroke(400, 600, len: 20);
    cache.commitStroke(fresh, style());
    expect(cache.debugStamps, inInclusiveRange(1, 4),
        reason: 'a pen lift stamps the tiles under the stroke');
    expect(cache.debugBakes, before,
        reason: 'and rebuilds nothing that was already there');
  });

  test('a stroke is drawn where it is, and nowhere else', () async {
    final cache = InkTileCache(tilePx: 256);
    addTearDown(cache.dispose);
    final s = stroke(300, 300, len: 60);
    final image = await _render(cache, [s], const Size(512, 512));
    final at = await _pixel(image, 330, 300);
    final away = await _pixel(image, 40, 40);
    expect(at.$1, lessThan(60), reason: 'ink where the stroke is');
    expect(away.$1, greaterThan(240), reason: 'bare page where it is not');
  });

  test('A HIGHLIGHTER STILL MULTIPLIES WHAT IS UNDER IT', () async {
    final cache = InkTileCache(tilePx: 256);
    addTearDown(cache.dispose);
    // A pen stroke, and a highlighter over it at full opacity: multiply leaves
    // black black, and a plane composited the wrong way would paint yellow.
    final pen = stroke(120, 200, len: 120);
    final hi = Stroke(
      tool: 'highlighter',
      colorHex: '#FFE100',
      size: 18,
      opacity: 1,
      x: const [120, 180, 240],
      y: const [200, 200, 200],
      p: const [1, 1, 1],
      t: const [0, 8, 16],
    );
    final image = await _render(cache, [pen, hi], const Size(400, 400));
    final over = await _pixel(image, 180, 200);
    expect(over.$1, lessThan(70), reason: 'black under a highlight stays black');
    expect(over.$3, lessThan(70), reason: 'and does not turn yellow');
    // Beside the pen stroke the highlight is its own colour on white.
    final beside = await _pixel(image, 180, 214);
    expect(beside.$1, greaterThan(200));
    expect(beside.$3, lessThan(120));
  });
}

/// Paint [strokes] through the cache onto a white page, the way the canvas does.
Future<ui.Image> _render(
    InkTileCache cache, List<Stroke> strokes, Size size) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, Offset.zero & size);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
  cache.paintInto(canvas, Offset.zero & size, strokes, style());
  final picture = rec.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  picture.dispose();
  return image;
}

/// (red, green, blue) at a point.
Future<(int, int, int)> _pixel(ui.Image image, int x, int y) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) throw StateError('no bytes');
  final i = (y * image.width + x) * 4;
  return (data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
}
