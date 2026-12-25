// **The stroke under the pen is solved once, not once per sample.**
//
// A wet stroke repaints on every stylus sample. Solving its whole outline each
// time is cost that grows with the stroke on the one path that has to keep up
// with the pen, which is what handwriting that lags on a long stroke looks
// like from the inside. `ink_painter.dart` keeps the settled part and solves
// only the end, so these pin what that must still be true of: the newest point
// is drawn, the pieces already solved are not solved again, and a stroke that
// would show a seam (a highlighter, anything translucent) is still solved whole.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

Stroke _stroke(int n, {String tool = 'pen', double opacity = 1.0}) => Stroke(
      tool: tool,
      colorHex: '#211F1B',
      size: 2.5,
      opacity: opacity,
      x: [for (var i = 0; i < n; i++) i * 4.0],
      y: [for (var i = 0; i < n; i++) 40 + 30 * math.sin(i / 9)],
    );

void _grow(Stroke s, int to) {
  for (var i = s.x.length; i < to; i++) {
    s.x.add(i * 4.0);
    s.y.add(40 + 30 * math.sin(i / 9));
  }
}

void main() {
  test('a short wet stroke is one path', () {
    final paths = InkPainter.debugWetPaths(_stroke(12), WetOutlineCache());
    expect(paths.length, 1);
  });

  test('a long wet stroke keeps its settled ink and only re-solves the end',
      () {
    final s = _stroke(60);
    final cache = WetOutlineCache();
    final first = InkPainter.debugWetPaths(s, cache);
    expect(first.length, 2, reason: 'the settled ink and the live end');
    final settledWidth = first.first.getBounds().width;

    _grow(s, 200);
    final second = InkPainter.debugWetPaths(s, cache);

    // The settled ink is the same PATH, not the same shape solved again: it is
    // one path that grows by a piece at a time, which is what lets its layer
    // stay cached between samples.
    expect(identical(first.first, second.first), isTrue,
        reason: 'the settled ink was solved into a new path');
    expect(second.first.getBounds().width, greaterThan(settledWidth),
        reason: 'the stroke grew, so more of it has settled');
    expect(second.length, 2,
        reason: 'still one settled path and one live end');
  });

  test('the live end does not redraw the settled ink', () {
    final s = _stroke(400);
    final cache = WetOutlineCache();
    final paths = InkPainter.debugWetPaths(s, cache);
    expect(paths.length, 2);
    // This is the whole of the lag fix: the layer that repaints per sample
    // carries the end of the stroke, not the scribble behind it.
    expect(paths.last.getBounds().contains(Offset(s.x.first, s.y.first)),
        isFalse,
        reason: 'the live end still covers the whole stroke');
    expect(cache.baked, greaterThan(300),
        reason: 'the settled part should be most of a 400-point stroke');
  });

  test('the newest point is drawn, at every sample', () {
    final s = _stroke(60);
    final cache = WetOutlineCache();
    for (final n in [61, 100, 137, 200]) {
      _grow(s, n);
      final paths = InkPainter.debugWetPaths(s, cache);
      // Within one sample spacing (the points are 4px apart), not exactly on
      // it: `streamline` pulls the drawn end back towards the previous point,
      // and the tapered cap puts the tip where it lands rather than where the
      // raw sample is. What matters is that nothing is left undrawn.
      final last = Offset(s.x.last, s.y.last);
      expect(paths.last.getBounds().inflate(4.0).contains(last), isTrue,
          reason: 'the pen is at $last and nothing was drawn there');
      // And the far end of the stroke is still covered.
      expect(
          paths.first
              .getBounds()
              .inflate(1.0)
              .contains(Offset(s.x.first, s.y.first)),
          isTrue);
    }
  });

  test('a highlighter is solved whole: pieces would darken at every seam', () {
    final s = _stroke(200, tool: 'highlighter');
    final cache = WetOutlineCache();
    expect(InkPainter.debugWetPaths(s, cache).length, 1);
    _grow(s, 300);
    expect(InkPainter.debugWetPaths(s, cache).length, 1);
  });

  test('a translucent pen is solved whole too', () {
    final s = _stroke(200, opacity: 0.4);
    expect(InkPainter.debugWetPaths(s, WetOutlineCache()).length, 1);
  });

  test('a cache that outlived its stroke is not trusted', () {
    final long = _stroke(200);
    final cache = WetOutlineCache();
    InkPainter.debugWetPaths(long, cache);
    expect(cache.baked, greaterThan(0));

    // The same object handed a shorter stroke: nothing it holds is true.
    final short = _stroke(20);
    final paths = InkPainter.debugWetPaths(short, cache);
    expect(paths.length, 1);
    expect(
        paths.first
            .getBounds()
            .inflate(4.0)
            .contains(Offset(short.x.last, short.y.last)),
        isTrue);
  });
}
