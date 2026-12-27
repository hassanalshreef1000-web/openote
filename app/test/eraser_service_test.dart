// **The eraser's two acceptance cases, plus what "page units" means.**
//
// The eraser is taken whole from HasanMajid/open-note (MIT); see
// `lib/canvas/eraser_service.dart` for what that means and why. Two bugs were
// fixed in the version this replaced, and the point of these tests is that
// taking someone else's code does not quietly bring either of them back:
//
//  1. Rubbing over a block of several strokes must not leave the untouched
//     strokes unerasable. That bug was the block's box being refitted from the
//     fragments of one pass, so the eraser's own cheap reject test then skipped
//     the block for ever. What the SERVICE has to promise for that is that a
//     stroke the circle misses comes back as the very same object, so the
//     caller keeps it and its geometry.
//  2. Erasing imported handwriting whose strokes carry no timing or pressure
//     must not crash. That is the empty `t`/`p` case below.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/model/models.dart';

/// A stroke from a list of points, with the optional channels only when asked
/// for - imported handwriting has neither pressure nor timing.
Stroke _stroke(List<Offset> pts,
    {bool pressure = false, bool timing = false}) {
  return Stroke(
    tool: 'pen',
    colorHex: '#211F1B',
    size: 2.5,
    x: [for (final p in pts) p.dx],
    y: [for (final p in pts) p.dy],
    p: pressure ? [for (var i = 0; i < pts.length; i++) 0.5] : const [],
    t: timing ? [for (var i = 0; i < pts.length; i++) i * 8] : const [],
  );
}

/// A straight line of [n] points, [step] apart, along x at [y].
List<Offset> _line(int n, {double step = 4, double y = 50}) =>
    [for (var i = 0; i < n; i++) Offset(i * step, y)];

void main() {
  group('the circle that misses', () {
    test('returns the very same stroke, so the caller keeps it untouched', () {
      final s = _stroke(_line(20));
      final out = EraserService.sliceStroke(s, const Offset(0, 500), 12);
      expect(out.length, 1);
      expect(identical(out.first, s), isTrue,
          reason: 'a stroke the eraser missed must not be rebuilt');
      expect(EraserService.hitTestStroke(s, const Offset(0, 500), 12), isFalse);
    });
  });

  group('the two acceptance cases', () {
    test('rubbing one stroke leaves its neighbours untouched and intact', () {
      // A block of three parallel lines, the way a paragraph of handwriting
      // sits: rub the middle one and the other two must survive exactly.
      final top = _stroke(_line(40, y: 20));
      final middle = _stroke(_line(40, y: 40));
      final bottom = _stroke(_line(40, y: 60));

      final after = [
        for (final s in [top, middle, bottom])
          ...EraserService.sliceStroke(s, const Offset(80, 40), 10),
      ];

      expect(identical(after.first, top), isTrue,
          reason: 'the stroke above the eraser was rebuilt');
      expect(identical(after.last, bottom), isTrue,
          reason: 'the stroke below the eraser was rebuilt');
      // The middle one is cut in two, and both halves are real strokes with
      // geometry the block's box can be refitted from.
      expect(after.length, 4);
      for (final s in after) {
        expect(s.x.length, greaterThan(1));
        final b = s.bounds();
        expect(b.maxX, greaterThan(b.minX));
      }
    });

    test('imported handwriting with no timing or pressure does not throw', () {
      final s = _stroke(_line(60));
      expect(s.t, isEmpty);
      expect(s.p, isEmpty);

      final out = EraserService.sliceStroke(s, const Offset(100, 50), 12);
      expect(out, isNotEmpty);
      for (final f in out) {
        expect(f.x.length, greaterThan(1));
        expect(f.t, isEmpty, reason: 'no timing to carry');
        // **The widths ARE carried now, and that is the fix, not a slip.**
        // A stroke with no pressure channel has its width SIMULATED from each
        // point's distance and the previous point's simulated pressure, so a
        // fragment left empty would be re-simulated from its own first point
        // and the ink it survived with would change width under the eraser.
        // The eraser freezes the pressures the stroke was painted with, and
        // the fragment keeps them (see `eraser_pixel_test.dart`, which caught
        // 87 pixels of new ink on exactly this case).
        expect(f.p.length, f.x.length,
            reason: 'the widths the stroke was drawn with have to travel');
        expect(f.streamlined, isTrue,
            reason: 'the fragment is the solved centreline; the painter must '
                'not solve it again');
      }
      // And the same for the whole-stroke eraser's hit test.
      expect(EraserService.hitTestStroke(s, const Offset(100, 50), 12), isTrue);
    });

    test('a stroke with timing keeps it, cut at the circle', () {
      final s = _stroke(_line(60), pressure: true, timing: true);
      final out = EraserService.sliceStroke(s, const Offset(100, 50), 12);
      expect(out.length, 2);
      for (final f in out) {
        expect(f.t.length, f.x.length);
        expect(f.p.length, f.x.length);
      }
      // The cut is at the circle's edge, not at the nearest sample: the gap
      // between the two fragments is about the diameter of the circle.
      //
      // **Plus the ink's own half width.** The eraser cuts the ink, not the
      // centre line the points describe, so the gap is `2 * (radius +
      // halfWidth)` — a stroke is drawn `size / 2` wider than its points (see
      // `EraserService.halfWidth`, and the fragments it used to leave behind).
      final left = out.first.bounds().maxX;
      final right = out.last.bounds().minX;
      // The ink's half width twice: once because the outline is drawn that far
      // outside the centre line, and once because the fragment's end is a cap
      // of that radius, which reaches back toward the eraser.
      final reach = 12 + 2 * EraserService.halfWidth(s);
      expect(right - left, closeTo(2 * reach, 1),
          reason: 'the ink should stop at the eraser, not at a sample');
    });
  });

  group('page units', () {
    test('a bigger radius erases more of the same stroke', () {
      final s = _stroke(_line(200));
      int remaining(double r) {
        var points = 0;
        for (final f in EraserService.sliceStroke(s, const Offset(200, 50), r)) {
          points += f.x.length;
        }
        return points;
      }

      expect(remaining(8), greaterThan(remaining(30)),
          reason: 'the radius is a length on the page, so it has to bite');
    });

    test('the hit test and the slice agree about a near miss', () {
      final s = _stroke(_line(50, y: 0));
      // Just outside the reach of the ink: the eraser's radius, plus the
      // stroke's own half width, plus the half width the fragment's cap reaches
      // back - and then a whole unit clear of that.
      final near = Offset(100, 9 + 2 * EraserService.halfWidth(s) + 1);
      expect(EraserService.hitTestStroke(s, near, 9), isFalse);
      expect(EraserService.sliceStroke(s, near, 9).length, 1);

      final on = Offset(100, 0);
      expect(EraserService.hitTestStroke(s, on, 9), isTrue);
    });

    test('a dot inside the circle goes, a dot outside stays', () {
      final dot = _stroke([const Offset(10, 10)]);
      expect(EraserService.sliceStroke(dot, const Offset(10, 10), 5), isEmpty);
      expect(EraserService.sliceStroke(dot, const Offset(40, 40), 5).length, 1);
    });
  });

  group('a fast rub is a swipe, not a row of discs', () {
    // The reported defect, in his words: *"a fast rub wasn't working before
    // neither now"*. Pen samples arrive 20-40 page px apart; the eraser is 12
    // wide. Testing only the sampled points leaves the ink between them, and a
    // fast rub is mostly gap.
    test('the band between two far-apart samples goes too', () {
      // A horizontal line at y=100, and a vertical fast rub across it: the
      // samples are at x=50 and x=150, so neither sample touches the line's
      // x=100 crossing at all.
      final line = _stroke([for (var i = 0; i < 60; i++) Offset(i * 2.0, 100)]);
      final from = const Offset(100, 40);
      final to = const Offset(100, 160);

      // Neither end alone reaches the ink.
      expect(EraserService.hitTestStroke(line, from, 12), isFalse);
      expect(EraserService.hitTestStroke(line, to, 12), isFalse);

      // The sweep does, and it leaves two fragments: the ink either side.
      expect(EraserService.hitTestCapsule(line, from, to, 12), isTrue);
      final out = EraserService.sliceCapsule(line, from, to, 12);
      expect(out.length, 2, reason: 'the swipe should cut the line in two');
      expect(out.first.bounds().maxY, lessThanOrEqualTo(100.0));
    });

    test('a sweep that misses still returns the same stroke', () {
      final line = _stroke([for (var i = 0; i < 30; i++) Offset(i * 2.0, 100)]);
      final out = EraserService.sliceCapsule(
          line, const Offset(0, 300), const Offset(200, 300), 12);
      expect(out.length, 1);
      expect(identical(out.first, line), isTrue);
    });

    test('a capsule erases a band, and the band is as wide as the radius', () {
      // A swipe ALONG a line: everything within the radius of that path goes,
      // and nothing outside it does. The two lines sit 9px and 18px below the
      // swipe, either side of a 12px radius.
      final near = _stroke([for (var i = 0; i < 80; i++) Offset(i * 2.0, 109)]);
      final far = _stroke([for (var i = 0; i < 80; i++) Offset(i * 2.0, 118)]);
      final from = const Offset(40, 100);
      final to = const Offset(80, 100);

      final cut = EraserService.sliceCapsule(near, from, to, 12);
      expect(cut.length, 2, reason: 'the stretch under the swipe should go');
      for (final f in cut) {
        final b = f.bounds();
        expect(b.maxX < 40 || b.minX > 80, isTrue,
            reason: 'a fragment survived under the swipe');
      }

      final whole = EraserService.sliceCapsule(far, from, to, 12);
      expect(whole.length, 1, reason: 'a line 18px away is outside a 12px sweep');
      expect(identical(whole.first, far), isTrue);
    });
  });

  test('a zig-zag is cut once per crossing, not once per point', () {
    // A dense scribble: 400 points within 200px, the shape a full-page
    // scribble makes. One small circle in the middle must cut it in two.
    final pts = [
      for (var i = 0; i < 400; i++)
        Offset(i * 0.5, 50 + 8 * math.sin(i / 3)),
    ];
    final s = _stroke(pts);
    final out = EraserService.sliceStroke(s, const Offset(100, 50), 6);
    // At least one cut, and fewer points than went in: the exact number of
    // crossings depends on where the wave passes the circle, and pinning that
    // would pin the sine rather than the eraser.
    expect(out.length, greaterThanOrEqualTo(2));
    var kept = 0;
    for (final f in out) {
      kept += f.x.length;
    }
    expect(kept, lessThan(400));
  });
}
