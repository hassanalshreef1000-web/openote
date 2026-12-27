import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../model/models.dart';
import 'ink_painter.dart';

/// **The eraser, in one place: hit test and slice, in page units.**
///
/// Taken whole from **HasanMajid/open-note** (MIT, `lib/features/canvas/
/// services/eraser_service.dart`), which is a Flutter app doing the same thing
/// with the same framework. The owner's instruction was to take a working
/// eraser from somewhere else rather than keep nursing our own: *"if you find an
/// eraser function somewhere that is better than ours, take it, do not keep
/// ours out of pride."* What came across is the shape of the thing: a radius in
/// **page units** with no zoom conversion anywhere, a hit test, a slice that
/// cuts a stroke into surviving runs, and the cut landing exactly on the
/// eraser's edge rather than at the nearest sample.
///
/// **One thing is ours, and it is the reason this file exists at all.** Their
/// eraser is a circle at each pointer sample, and the owner reported what that
/// does on a phone: *"a fast rub wasn't working before neither now"*. Pen
/// samples arrive 20-40 page pixels apart while the eraser is 12 wide, so a
/// fast rub passes over ink without ever sampling on it. So the shape erased is
/// the **capsule swept from the previous sample to this one** — the eraser's
/// path, not a row of discs.
///
/// **Why a capsule and not sub-stepping.** Sub-stepping the segment at a
/// fraction of the radius means running the whole slice pass two, three, four
/// times per sample, each one allocating its own fragments; on a page of dense
/// ink that is the same work multiplied, and the multiplier grows exactly when
/// the hand moves fastest. A capsule costs ONE pass: the inside test becomes
/// "within the radius of a segment" instead of "within the radius of a point",
/// which is a handful of extra multiplies per point, and the cut is found by
/// bisecting only the segments that actually straddle the edge. One pass,
/// no extra allocation, and the cost does not change with how fast the hand is
/// moving.
///
/// Deliberately NOT taken from theirs: the per-sample circle, for the reason
/// above, and their cursor's hardcoded colours (ours uses the theme's).
class EraserService {
  EraserService._();

  /// **How far the ink reaches either side of the stroke's own centre line.**
  ///
  /// A stroke is a list of points and the painter turns those points into a
  /// perfect-freehand OUTLINE: `InkPainter._outlineRange` asks for
  /// `size: s.size * (s.tool == 'highlighter' ? 3 : 1)`, so the drawn mark is
  /// about `size / 2` wider than the line the points describe (1.5x that for a
  /// highlighter, whose outline is three times as wide).
  ///
  /// The eraser has to cut at the edge of the INK, not at the centre line.
  /// Cutting the centre line left a stub of every clipped stroke whose ink
  /// still reached `size / 2` into the rubbed area, which on a dense scribble
  /// is a fragment at every crossing: reported as *"when it erases it leaves
  /// pieces"*.
  static double halfWidth(Stroke s) =>
      s.size * (s.tool == 'highlighter' ? 3 : 1) / 2;

  /// Tests whether the eraser's capsule — the sweep from [from] to [to], of
  /// [radius] (page units) — touches [stroke]. With `from == to` this is their
  /// circle, which is what a tap is.
  static bool hitTestCapsule(
      Stroke stroke, Offset from, Offset to, double radius) {
    final n = stroke.x.length;
    if (n == 0) return false;
    // The ink's edge plus the cap, exactly as [sliceCapsule] cuts it - the two
    // have to agree, or the eraser touches a stroke and then declines to cut
    // it. See the radius note in [sliceCapsule].
    final r = radius + 2 * halfWidth(stroke);

    // 1. Broad-phase rejection: the stroke's box against the capsule's box.
    final b = stroke.bounds();
    final box = Rect.fromPoints(from, to).inflate(r);
    if (b.maxX < box.left ||
        b.minX > box.right ||
        b.maxY < box.top ||
        b.minY > box.bottom) {
      return false;
    }

    // 2. A dot.
    if (n == 1) {
      return _distToSegment(Offset(stroke.x[0], stroke.y[0]), from, to) <= r;
    }

    // 3. Narrow phase: every stroke segment against the eraser's sweep.
    for (var i = 0; i < n - 1; i++) {
      final p1 = Offset(stroke.x[i], stroke.y[i]);
      final p2 = Offset(stroke.x[i + 1], stroke.y[i + 1]);
      if (_segmentsWithin(p1, p2, from, to, r)) return true;
    }
    return false;
  }

  /// A circle's hit test: the capsule with both ends at the same place.
  static bool hitTestStroke(Stroke stroke, Offset pointer, double radius) =>
      hitTestCapsule(stroke, pointer, pointer, radius);

  /// Slices [stroke] with the eraser's capsule from [from] to [to], of
  /// [radius] (page units). Returns the surviving fragments: `[stroke]` itself
  /// when the eraser misses, `[]` when nothing survives.
  static List<Stroke> sliceCapsule(
      Stroke stroke, Offset from, Offset to, double radius) {
    final n = stroke.x.length;
    if (n == 0) return [];
    // **Cut at the ink's edge, not the centre line's.** The eraser's own radius
    // is what the ring shows; the stroke's half width is what the paint adds
    // outside that line, and ink inside the swept area is ink that must go.
    //
    // **And stand off by one more half width, for the cap.** The outline is
    // filled with a round cap at every end, and a fragment's end is a cap of
    // radius half the stroke width. Cutting the centre line at `radius + half
    // width` therefore left ink reaching to `radius` - half a stroke width
    // inside the band the eraser had just cleared, and on a thick stroke that
    // is twenty page units of ink filling the gap back in from both sides.
    // Cutting at `radius + 2 * half width` puts the cap's outer edge exactly on
    // the eraser's edge, which is where the ink is supposed to stop.
    final hw = halfWidth(stroke);
    final r = radius + 2 * hw;

    // 1. Broad phase, exactly as the hit test.
    final b = stroke.bounds();
    final box = Rect.fromPoints(from, to).inflate(r);
    if (b.maxX < box.left ||
        b.minX > box.right ||
        b.maxY < box.top ||
        b.minY > box.bottom) {
      return [stroke];
    }

    // 2. A dot.
    if (n == 1) {
      return _distToSegment(Offset(stroke.x[0], stroke.y[0]), from, to) <= r
          ? []
          : [stroke];
    }

    // **Cut what is drawn, not what was recorded** (see [frozenGeometry]).
    // A stroke that has already been cut carries the solved positions, so it
    // is cut as it stands; anything else is frozen first. The broad phase above
    // stays on the recorded points, which can only be wider: `streamline` pulls
    // every point toward the previous one, so the solved geometry never leaves
    // the recorded one's box.
    final src = stroke.streamlined ? stroke : frozenGeometry(stroke);
    final m = src.x.length;
    if (m < 2) return [stroke];

    bool isInside(Offset p) => _distToSegment(p, from, to) <= r;

    // Runs of surviving points, with the crossing points spliced in at the
    // capsule's edge. `p` and `t` ride along where the stroke has them; a
    // stroke with no timing (imported handwriting) simply has none to carry,
    // which is why nothing here indexes `t` blindly.
    final runs = <List<_Pt>>[];
    var run = <_Pt>[];

    _Pt at(int i) => _Pt(
          src.x[i],
          src.y[i],
          i < src.p.length ? src.p[i] : 0.5,
          i < src.t.length ? src.t[i] : null,
        );

    if (!isInside(Offset(src.x[0], src.y[0]))) run.add(at(0));

    for (var i = 0; i < m - 1; i++) {
      final p1 = at(i);
      final p2 = at(i + 1);
      final p1Inside = isInside(Offset(p1.x, p1.y));
      final p2Inside = isInside(Offset(p2.x, p2.y));

      if (!p1Inside && !p2Inside) {
        // **Both ends outside is not "no crossing".** A long segment can pass
        // straight through — a stroke drawn quickly has points far apart, and
        // that is exactly the stroke this eraser is for. Asking only the
        // MIDPOINT was wrong: the inside of a straight segment through a convex
        // capsule is one interval, and a chord that sits near either end leaves
        // the midpoint outside. That is the fast zigzag, where the eraser
        // clipped the ink and left the middle of the segment uncut.
        final chord = _chord(p1, p2, isInside, r);
        if (chord == null) {
          run.add(p2);
          continue;
        }
        run.add(chord.$1);
        if (run.length > 1) runs.add(run);
        run = [chord.$2, p2];
        continue;
      }
      if (p1Inside && p2Inside) continue; // both erased

      if (p1Inside) {
        // Leaving: the next run starts at the edge, and [p2] is its second
        // point — the loop will not add it anywhere else.
        run = [_crossing(p1, p2, isInside, true), p2];
      } else {
        // Entering: the surviving run ends at the edge, and the next one is
        // empty until the eraser is left again.
        run.add(_crossing(p1, p2, isInside, false));
        if (run.length > 1) runs.add(run);
        run = [];
      }
    }

    if (run.length > 1) runs.add(run);
    if (runs.isEmpty) return [];

    return [
      for (final kept in runs)
        if (kept.isNotEmpty) _strokeFrom(kept, src),
    ];
  }

  /// **The centreline the painter actually draws, frozen into a stroke.**
  ///
  /// A cut may only remove ink, and it could not: the slice split the stroke's
  /// own points and let the painter solve each fragment, and that solver is
  /// history-dependent. `getStrokePoints` interpolates every point toward the
  /// one before it (`streamline`), so the same points solved from a fragment's
  /// first point land somewhere else entirely - the whole centreline of the
  /// fragment moves, not just its ends. Measured with `eraser_pixel_test.dart`
  /// on the build that shipped the cap standoff: a thin stroke's survivors lit
  /// 57 pixels that were ink nowhere near the sweep (y 215-216 against a sweep
  /// at y 150), a six-wide stroke 87, a block of four 292 - and a 36-wide
  /// stroke none, because its own radius covers the same displacement. That is
  /// the reported *"it is still pushed"*, and it is why counting ink could not
  /// see it: the total only falls.
  ///
  /// So the cut is made on the positions the painter solved, and the fragments
  /// carry them with [Stroke.streamlined] set, which is what stops the painter
  /// solving them a second time. The width channel is frozen with them: a
  /// stroke with no pressure channel has its pressure simulated from each
  /// point's distance, and a fragment would otherwise be re-simulated from its
  /// own first point.
  /// How many strokes this process has solved before cutting them. The freeze
  /// is the one cost the cut added (see [frozenGeometry]); `ink_page_cost_test`
  /// counts it per erase sample and times it against the same sample with the
  /// geometry already frozen.
  @visibleForTesting
  static int freezeCount = 0;

  static Stroke frozenGeometry(Stroke s) {
    freezeCount++;
    final solved = InkPainter.solvedPoints(s);
    if (solved.isEmpty) return s;
    final widths = InkPainter.paintedPressures(s, solved);
    // `t` is per sample of the stroke's own points, and the solved points are a
    // subsequence of them; each one takes the time of the nearest original
    // point. Nothing reads `t` but the exporter, so an approximation here
    // cannot move ink.
    final times = <int>[];
    final hasT = s.t.length >= s.x.length;
    var j = 0;
    for (final q in solved) {
      while (j + 1 < s.x.length) {
        final dx0 = q.point.x - s.x[j], dy0 = q.point.y - s.y[j];
        final dx1 = q.point.x - s.x[j + 1], dy1 = q.point.y - s.y[j + 1];
        if (dx1 * dx1 + dy1 * dy1 < dx0 * dx0 + dy0 * dy0) {
          j++;
        } else {
          break;
        }
      }
      if (hasT) times.add(s.t[j]);
    }
    return Stroke(
      tool: s.tool,
      colorHex: s.colorHex,
      size: s.size,
      opacity: s.opacity,
      x: [for (final q in solved) q.point.x],
      y: [for (final q in solved) q.point.y],
      p: widths,
      t: times,
      strokeStart: s.strokeStart,
      streamlined: true,
    );
  }

  /// A circle's slice: the capsule with both ends at the same place.
  static List<Stroke> sliceStroke(
          Stroke stroke, Offset center, double radius) =>
      sliceCapsule(stroke, center, center, radius);

  /// Where [p1]-[p2] enters and leaves the capsule, or null when it misses.
  ///
  /// The capsule is convex, so the inside of a straight segment is ONE
  /// interval. Step along the segment a quarter of a radius at a time, take the
  /// first and last step found inside, and bisect both ends of that interval. A
  /// chord shorter than the step is a graze on the very edge of the eraser and
  /// is left uncut, which is the harmless direction: the ink's own half width
  /// already covers it.
  static (_Pt, _Pt)? _chord(
      _Pt p1, _Pt p2, bool Function(Offset) isInside, double radius) {
    final len = (Offset(p2.x, p2.y) - Offset(p1.x, p1.y)).distance;
    final step = math.max(radius / 4, 0.5);
    final steps = math.max(2, (len / step).ceil());
    int? first;
    var last = -1;
    for (var k = 1; k < steps; k++) {
      final q = _lerp(p1, p2, k / steps);
      if (isInside(Offset(q.x, q.y))) {
        first ??= k;
        last = k;
      }
    }
    if (first == null) return null;
    final entry = _crossing(_lerp(p1, p2, (first - 1) / steps),
        _lerp(p1, p2, first / steps), isInside, false);
    final exit = _crossing(_lerp(p1, p2, last / steps),
        _lerp(p1, p2, (last + 1) / steps), isInside, true);
    return (entry, exit);
  }

  /// A point [t] of the way from [a] to [b], channels carried along.
  static _Pt _lerp(_Pt a, _Pt b, double t) => _Pt(
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.p + (b.p - a.p) * t,
        a.t == null || b.t == null
            ? a.t
            : (a.t! + (b.t! - a.t!) * t).round(),
      );

  /// Where the segment [p1]-[p2] crosses the capsule's edge, by bisection.
  ///
  /// Bisection rather than a closed form because the edge here is a capsule's,
  /// not a circle's: the distance test is the truth, and asking it twelve times
  /// costs less than a special case per shape. Twelve halvings of a 40-page-px
  /// segment is a hundredth of a pixel, and it runs only for the segments that
  /// actually straddle the edge.
  static _Pt _crossing(
      _Pt p1, _Pt p2, bool Function(Offset) isInside, bool p1Inside) {
    var a = p1, b = p2;
    for (var k = 0; k < 12; k++) {
      final mid = _Pt(
        (a.x + b.x) / 2,
        (a.y + b.y) / 2,
        (a.p + b.p) / 2,
        a.t == null || b.t == null ? a.t : ((a.t! + b.t!) / 2).round(),
      );
      final inside = isInside(Offset(mid.x, mid.y));
      if (inside == p1Inside) {
        a = mid;
      } else {
        b = mid;
      }
    }
    return b;
  }

  /// One surviving run, as a stroke of ours: the same brush, and the optional
  /// channels carried only where the source stroke had them.
  static Stroke _strokeFrom(List<_Pt> run, Stroke from) {
    final hasP = from.p.length >= from.x.length;
    final hasT = from.t.length >= from.x.length;
    return Stroke(
      tool: from.tool,
      colorHex: from.colorHex,
      size: from.size,
      opacity: from.opacity,
      x: [for (final q in run) q.x],
      y: [for (final q in run) q.y],
      p: hasP ? [for (final q in run) q.p] : const [],
      t: hasT ? [for (final q in run) q.t ?? 0] : const [],
      strokeStart: from.strokeStart,
      // The fragment's points are the solved positions it was cut from, so the
      // painter must not solve them again - that is the whole point of cutting
      // the solved geometry.
      streamlined: from.streamlined,
    );
  }

  /// Are the two segments [p1]-[p2] and [a]-[b] within [radius] of each other?
  ///
  /// Four endpoint-to-segment distances, which is the exact distance between
  /// two segments: the closest pair always includes an endpoint of one of them.
  static bool _segmentsWithin(
      Offset p1, Offset p2, Offset a, Offset b, double radius) {
    final r2 = radius * radius;
    if (_distSqToSegment(p1, a, b) <= r2) return true;
    if (_distSqToSegment(p2, a, b) <= r2) return true;
    if (_distSqToSegment(a, p1, p2) <= r2) return true;
    if (_distSqToSegment(b, p1, p2) <= r2) return true;
    return false;
  }

  /// Distance from [p] to the segment [a]-[b].
  static double _distToSegment(Offset p, Offset a, Offset b) =>
      math.sqrt(_distSqToSegment(p, a, b));

  /// SQUARED distance from [p] to the segment [a]-[b]. No sqrt, because this
  /// runs for every point of every stroke on every sample.
  static double _distSqToSegment(Offset p, Offset a, Offset b) {
    final abx = b.dx - a.dx, aby = b.dy - a.dy;
    final len2 = abx * abx + aby * aby;
    if (len2 <= 1e-9) {
      final dx = p.dx - a.dx, dy = p.dy - a.dy;
      return dx * dx + dy * dy;
    }
    final t =
        (((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / len2).clamp(0.0, 1.0);
    final dx = p.dx - (a.dx + abx * t), dy = p.dy - (a.dy + aby * t);
    return dx * dx + dy * dy;
  }
}

/// A point of the stroke being sliced, with the optional channels attached so
/// they can be interpolated at a crossing.
class _Pt {
  const _Pt(this.x, this.y, this.p, this.t);
  final double x, y, p;
  final int? t;
}
