import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../model/models.dart';

/// **The eraser, in one place: hit test and slice, in page units.**
///
/// Taken whole from **HasanMajid/open-note** (MIT, `lib/features/canvas/
/// services/eraser_service.dart`), which is a Flutter app doing the same thing
/// with the same framework. The owner's instruction was to take a working
/// eraser from somewhere else rather than keep nursing our own: *"if you find an
/// eraser function somewhere that is better than ours, take it, do not keep
/// ours out of pride."* The two places it is better are the ones that were
/// reported broken:
///
///  * **The radius is a page size, not a screen size.** Every function here
///    takes a radius in page units and never divides by a zoom, so the same
///    setting erases the same amount of the page at every zoom level, and the
///    cursor drawn from it grows when the page does.
///  * **The cut is where the eraser CROSSES the line**, not where it happens to
///    land on a sampled point: the segment-circle intersection below finds the
///    exact crossing, so a stroke drawn quickly (points far apart) is cut at the
///    boundary of the circle rather than losing a whole sample's worth of ink.
///
/// What is OURS here is only the data model: our [Stroke] stores parallel
/// `x`/`y`/`p`/`t` channels and the Ink Data Spec's optional channels, where
/// theirs stores a list of points. The algorithm is theirs line for line,
/// including the quadratic, the run walk and the order of the four cases.
///
/// Deliberately NOT taken from theirs: nothing. Their slicing replaces ours.
class EraserService {
  EraserService._();

  /// Tests whether an eraser circle at [pointer] with [radius] (page units)
  /// intersects [stroke].
  static bool hitTestStroke(Stroke stroke, Offset pointer, double radius) {
    final n = stroke.x.length;
    if (n == 0) return false;

    // 1. Broad-phase rejection: the stroke's box, grown by the radius.
    final b = stroke.bounds();
    if (pointer.dx < b.minX - radius ||
        pointer.dx > b.maxX + radius ||
        pointer.dy < b.minY - radius ||
        pointer.dy > b.maxY + radius) {
      return false;
    }

    // 2. A dot.
    if (n == 1) {
      return (Offset(stroke.x[0], stroke.y[0]) - pointer).distance <= radius;
    }

    // 3. Narrow phase: every segment.
    for (var i = 0; i < n - 1; i++) {
      final p1 = Offset(stroke.x[i], stroke.y[i]);
      final p2 = Offset(stroke.x[i + 1], stroke.y[i + 1]);
      if (_distanceToSegment(pointer, p1, p2) <= radius) return true;
    }
    return false;
  }

  /// Slices [stroke] with an eraser circle at [center] of [radius] (page
  /// units). Returns the surviving fragments: `[stroke]` itself when the circle
  /// misses, `[]` when nothing survives.
  static List<Stroke> sliceStroke(
      Stroke stroke, Offset center, double radius) {
    final n = stroke.x.length;
    if (n == 0) return [];

    // 1. Broad phase, exactly as the hit test.
    final b = stroke.bounds();
    if (center.dx < b.minX - radius ||
        center.dx > b.maxX + radius ||
        center.dy < b.minY - radius ||
        center.dy > b.maxY + radius) {
      return [stroke];
    }

    // 2. A dot.
    if (n == 1) {
      return (Offset(stroke.x[0], stroke.y[0]) - center).distance <= radius
          ? []
          : [stroke];
    }

    final r2 = radius * radius;
    bool isInside(Offset p) {
      final dx = p.dx - center.dx;
      final dy = p.dy - center.dy;
      return (dx * dx + dy * dy) <= r2;
    }

    // Runs of surviving points, with the crossing points spliced in at the
    // circle's edge. `p` and `t` ride along where the stroke has them; a
    // stroke with no timing (imported handwriting) simply has none to carry,
    // which is why nothing here indexes `t` blindly.
    final runs = <List<_Pt>>[];
    var run = <_Pt>[];

    _Pt at(int i) => _Pt(
          stroke.x[i],
          stroke.y[i],
          i < stroke.p.length ? stroke.p[i] : 0.5,
          i < stroke.t.length ? stroke.t[i] : null,
        );

    if (!isInside(Offset(stroke.x[0], stroke.y[0]))) run.add(at(0));

    for (var i = 0; i < n - 1; i++) {
      final p1 = at(i);
      final p2 = at(i + 1);
      final p1Inside = isInside(Offset(p1.x, p1.y));
      final p2Inside = isInside(Offset(p2.x, p2.y));
      final hits = _findSegmentCircleIntersections(p1, p2, center, radius);

      if (!p1Inside && !p2Inside) {
        if (hits.isEmpty) {
          run.add(p2);
        } else if (hits.length == 2) {
          // Piercing: out, in, out.
          final q1 = hits[0];
          final q2 = hits[1];
          run.add(q1);
          if (run.length > 1) runs.add(run);
          run = [q2, p2];
        } else {
          run.add(p2);
        }
      } else if (!p1Inside && p2Inside) {
        // Entering.
        if (hits.isNotEmpty) run.add(hits.first);
        if (run.length > 1) runs.add(run);
        run = [];
      } else if (p1Inside && !p2Inside) {
        // Leaving.
        run = hits.isNotEmpty ? [hits.last, p2] : [p2];
      } else {
        // Both inside: erased.
      }
    }

    if (run.length > 1) runs.add(run);
    if (runs.isEmpty) return [];

    return [
      for (final r in runs)
        if (r.isNotEmpty) _strokeFrom(r, stroke),
    ];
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
    );
  }

  /// The roots of the segment [p1]-[p2] against the circle, as points, with
  /// pressure and time interpolated along the segment — the boundary of the
  /// eraser is a real cut, so the ink stops exactly there.
  static List<_Pt> _findSegmentCircleIntersections(
      _Pt p1, _Pt p2, Offset center, double radius) {
    final dx = p2.x - p1.x;
    final dy = p2.y - p1.y;
    final fx = p1.x - center.dx;
    final fy = p1.y - center.dy;

    final a = dx * dx + dy * dy;
    if (a == 0) return const [];

    final b = 2 * (fx * dx + fy * dy);
    final c = (fx * fx + fy * fy) - radius * radius;

    final discriminant = b * b - 4 * a * c;
    if (discriminant < 0) return const [];

    final sqrtDisc = math.sqrt(discriminant);
    final t1 = (-b - sqrtDisc) / (2 * a);
    final t2 = (-b + sqrtDisc) / (2 * a);

    final out = <_Pt>[];
    for (final t in ([t1, t2]..sort())) {
      if (t >= 0.0 && t <= 1.0) {
        out.add(_Pt(
          p1.x + t * dx,
          p1.y + t * dy,
          p1.p + t * (p2.p - p1.p),
          p1.t == null || p2.t == null
              ? p1.t
              : (p1.t! + t * (p2.t! - p1.t!)).round(),
        ));
      }
    }
    return out;
  }

  /// Shortest distance from [p] to the segment [v]-[w].
  static double _distanceToSegment(Offset p, Offset v, Offset w) {
    final l2 = (v.dx - w.dx) * (v.dx - w.dx) + (v.dy - w.dy) * (v.dy - w.dy);
    if (l2 == 0) return (p - v).distance;
    final t = math.max(
      0.0,
      math.min(
        1.0,
        ((p.dx - v.dx) * (w.dx - v.dx) + (p.dy - v.dy) * (w.dy - v.dy)) / l2,
      ),
    );
    final projection =
        Offset(v.dx + t * (w.dx - v.dx), v.dy + t * (w.dy - v.dy));
    return (p - projection).distance;
  }
}

/// A point of the stroke being sliced, with the optional channels attached so
/// they can be interpolated at a crossing.
class _Pt {
  const _Pt(this.x, this.y, this.p, this.t);
  final double x, y, p;
  final int? t;
}
