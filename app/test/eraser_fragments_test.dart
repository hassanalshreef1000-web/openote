// **The eraser must take the INK, not just the line the points describe.**
//
// Reported: *"when it erases it leaves pieces, it erases in a strange way"*. A
// dense scribble rubbed back and forth with the area eraser came back as short
// fragments scattered through the swept area rather than coming clean, and
// there were two separate ways to leave them:
//
//  * the cut was made on the stroke's CENTRE LINE. A stroke is drawn as a
//    perfect-freehand outline `size / 2` wider than its points (three times as
//    wide for a highlighter), so every stroke the capsule merely clipped kept a
//    stub of ink inside the rubbed area;
//  * a long segment whose two ends were both outside the capsule was decided by
//    its MIDPOINT. The inside of a straight segment through a convex capsule is
//    one interval, and a chord that sits near either end leaves the midpoint
//    outside, so a fast sweep clipped the ink and left the middle uncut.
//
// The cases below are the ones that fail: a dense multi-stroke scribble and a
// fast zigzag sweep, not one clean line. A clean line passed before the fix,
// which is why this got through.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/model/models.dart';

Stroke _line(
  List<double> xs,
  List<double> ys, {
  double size = 8,
  String tool = 'pen',
}) =>
    Stroke(
      tool: tool,
      colorHex: '#211F1B',
      size: size,
      x: xs,
      y: ys,
      p: List<double>.filled(xs.length, 0.5),
      t: List<int>.filled(xs.length, 0),
    );

/// Distance from [p] to the segment [a]-[b], for the assertions only.
double _dist(Offset p, Offset a, Offset b) {
  final abx = b.dx - a.dx, aby = b.dy - a.dy;
  final len2 = abx * abx + aby * aby;
  if (len2 <= 1e-9) return (p - a).distance;
  final t =
      (((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / len2).clamp(0.0, 1.0);
  return (p - Offset(a.dx + abx * t, a.dy + aby * t)).distance;
}

/// The closest any surviving point of [strokes] comes to the sweep.
double _nearestInk(List<Stroke> strokes, Offset from, Offset to) {
  var best = double.infinity;
  for (final s in strokes) {
    for (var i = 0; i < s.x.length; i++) {
      final d = _dist(Offset(s.x[i], s.y[i]), from, to);
      if (d < best) best = d;
    }
  }
  return best;
}

/// One sample of the area eraser, the way `PageCanvas._eraseAt` does it: every
/// stroke sliced, survivors kept, then the next sample slices those.
List<Stroke> _sweep(List<Stroke> strokes, Offset from, Offset to, double radius) {
  final out = <Stroke>[];
  for (final s in strokes) {
    final frags = EraserService.sliceCapsule(s, from, to, radius);
    if (frags.length == 1 && identical(frags.first, s)) {
      out.add(s);
      continue;
    }
    out.addAll(frags);
  }
  return out;
}

void main() {
  test('the cut takes the ink either side of the line, not the line itself', () {
    // A thick stroke along y = 0. The sweep passes 14 units above it: outside
    // the eraser's own 8, but well inside the ink of a stroke drawn 20 wide.
    final ink = _line(
      [for (var x = 0.0; x <= 100; x += 5) x],
      List<double>.filled(21, 0),
      size: 20,
    );
    final reach = 8 + EraserService.halfWidth(ink); // 8 + 10
    final out = EraserService.sliceCapsule(
        ink, const Offset(40, 14), const Offset(60, 14), 8);

    expect(identical(out.length == 1 ? out.first : null, ink), isFalse,
        reason: 'the sweep clipped this stroke and must have cut it');
    expect(out, hasLength(2), reason: 'one fragment either side of the sweep');
    // Nothing that survives may be inside the swept band, measured to the ink.
    expect(_nearestInk(out, const Offset(40, 14), const Offset(60, 14)),
        greaterThan(reach - 0.5));
  });

  test('a segment that crosses near one end is cut, not missed', () {
    // Both ends outside, midpoint 90 away, and the sweep runs straight through
    // the middle of it. This is the fast-sweep case.
    final ink = _line([0, 200], [0, 0], size: 2);
    final reach = 5 + EraserService.halfWidth(ink); // 5 + 1
    final out = EraserService.sliceCapsule(
        ink, const Offset(10, -20), const Offset(10, 20), 5);

    expect(out, hasLength(2), reason: 'the sweep goes through, so two remain');
    expect(_nearestInk(out, const Offset(10, -20), const Offset(10, 20)),
        greaterThan(reach - 0.5));
    // And the gap really is where the sweep went, not somewhere else.
    expect(out.first.x.last, lessThan(10));
    expect(out.last.x.first, greaterThan(10));
  });

  test('a dense scribble comes clean under a fast zigzag', () {
    // Six strokes 6 apart, points 4 apart, and a sweep that jumps 50 units a
    // sample: exactly the case that left fragments scattered through the band.
    final scribble = [
      for (var row = 0; row < 6; row++)
        _line(
          [for (var x = 0.0; x <= 120; x += 4) x],
          List<double>.filled(31, row * 6.0),
          size: 6,
        ),
    ];
    const radius = 6.0;
    final reach = radius + EraserService.halfWidth(scribble.first); // 6 + 3
    final samples = <Offset>[
      const Offset(10, -10),
      const Offset(30, 40),
      const Offset(60, -10),
      const Offset(90, 40),
      const Offset(120, -10),
    ];
    var survivors = scribble;
    for (var i = 0; i < samples.length - 1; i++) {
      survivors = _sweep(survivors, samples[i], samples[i + 1], radius);
    }
    expect(survivors, isNotEmpty, reason: 'a zigzag does not take the page');
    for (var i = 0; i < samples.length - 1; i++) {
      expect(_nearestInk(survivors, samples[i], samples[i + 1]),
          greaterThan(reach - 0.5),
          reason: 'ink survived inside sweep ${i + 1}');
    }
  });

  test('a highlighter is cut at its own, wider width', () {
    // A highlighter's outline is three times the stroke's size, so the ink of a
    // 6-wide highlighter reaches 9 either side.
    final ink = _line(
      [for (var x = 0.0; x <= 60; x += 5) x],
      List<double>.filled(13, 0),
      size: 6,
      tool: 'highlighter',
    );
    final reach = 2 + EraserService.halfWidth(ink); // 2 + 9
    final out = EraserService.sliceCapsule(
        ink, const Offset(20, 8), const Offset(40, 8), 2);
    expect(identical(out.length == 1 ? out.first : null, ink), isFalse,
        reason: 'the sweep is inside the highlighter ink and must cut');
    expect(_nearestInk(out, const Offset(20, 8), const Offset(40, 8)),
        greaterThan(reach - 0.5));
  });

  test('a stroke the sweep misses is returned as the very same object', () {
    // The caller keeps the identical object as its "nothing happened" answer,
    // and that is what lets the painter's outline cache survive the sample.
    final ink = _line([0, 50], [0, 0], size: 4);
    final out =
        EraserService.sliceCapsule(ink, const Offset(0, 200), const Offset(50, 200), 5);
    expect(out, hasLength(1));
    expect(identical(out.first, ink), isTrue);
  });
}
