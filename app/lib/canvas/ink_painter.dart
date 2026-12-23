import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:perfect_freehand/perfect_freehand.dart';

import '../core/perf_probe.dart';
import '../model/models.dart';

Color colorFromHex(String hex) =>
    Color(0xFF000000 | (int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0));

/// Renders strokes as pressure-responsive variable-width outlines
/// (Ink Data Spec §4 — the perfect-freehand pipeline).
///
/// A stroke whose brush colour is `"auto"` (no explicit colour chosen — e.g.
/// OneNote-imported ink with the default pen) renders in [autoColor], the
/// theme's default ink: dark on a light page, light on a dark page — the same
/// contract as default text colour. Explicitly-coloured strokes always keep
/// their colour.
class InkPainter extends CustomPainter {
  InkPainter(this.strokes,
      {this.wet,
      this.moving = const [],
      this.movingOffset,
      this.autoColor = const Color(0xFF211F1B),
      this.documentRects = const [],
      this.overDocument,
      super.repaint});
  final List<Stroke> strokes;

  /// Strokes a drag is carrying, painted shifted by [movingOffset] — read at
  /// paint time, so a drag repaints this layer without anything being rebuilt
  /// or any outline being solved again. Painted after [strokes], so what is
  /// being moved is on top while it moves.
  final List<Stroke> moving;
  final ValueListenable<Offset>? movingOffset;
  final Stroke? wet; // in-progress stroke, drawn last (mutated between repaints)
  final Color autoColor;

  /// Page-space rectangles of anything that brings its own background — an
  /// imported picture, a PDF page.
  final List<Rect> documentRects;

  /// **What `auto` means on top of one of those.**
  ///
  /// Reported: *"I can't reliably write over imported images/PDFs … Automatic
  /// white ink is also invisible on white documents in dark mode."* Quite so:
  /// `auto` meant "contrast with the PAGE", and on a dark page that is white
  /// ink — which then disappears against the white scan the person is actually
  /// writing on.
  ///
  /// The rule is deliberately one rule, not a per-pixel inverse: **a document
  /// brings its own background, so ink on top of it contrasts with the
  /// document rather than with the page.** Scans, PDFs, screenshots and
  /// diagrams are overwhelmingly light, so that means dark ink, in either
  /// theme — which is also what a pen on paper does, and therefore what
  /// somebody expects without being told. Anyone writing on a genuinely dark
  /// picture picks a colour, and a chosen colour is never overridden.
  ///
  /// Null keeps the old behaviour, for surfaces with no page to inspect.
  final Color? overDocument;

  /// Which colour an `auto` stroke resolves to.
  ///
  /// Decided per stroke rather than per block: one ink block can easily run
  /// off the side of a picture, and half a word changing colour mid-stroke
  /// would be worse than either answer. The stroke's MIDPOINT decides, so a
  /// stroke that mostly sits on the picture reads as being on the picture.
  static bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Color autoFor(Stroke s, {Offset shift = Offset.zero}) {
    final over = overDocument;
    if (over == null || documentRects.isEmpty || s.x.isEmpty) return autoColor;
    final mid = s.x.length ~/ 2;
    final at = Offset(s.x[mid], s.y[mid]) + shift;
    for (final r in documentRects) {
      if (r.contains(at)) return over;
    }
    return autoColor;
  }

  /// Tessellated outlines, attached to the **Stroke object itself**.
  ///
  /// Solving a stroke's variable-width outline (`getStroke`) is the expensive
  /// part of drawing ink, and it used to run for every visible stroke on every
  /// repaint. Because wet ink repaints once per stylus sample (100+/s), a page
  /// carrying a few hundred imported strokes re-solved all of them per sample —
  /// the dominant cost of inking on imported pages.
  ///
  /// Keyed by object identity rather than `Stroke.id` on purpose: stroke
  /// coordinates are page-absolute and are **mutated in place** when an ink
  /// block is dragged, so an id-keyed cache would hand back stale geometry.
  /// The canvas re-decodes strokes into fresh objects whenever a block's
  /// `updatedAt` changes, which invalidates these entries automatically. An
  /// [Expando] also holds its keys weakly, so nothing needs evicting.
  static final Expando<Path> _outlines = Expando<Path>('inkOutline');

  @override
  void paint(Canvas canvas, Size size) {
    // **The instrumented build's two numbers.** One painter is one layer, and
    // the canvas builds two of them: one for the committed strokes (`wet` is
    // null there) and one for the stroke under the pen. Timing each whole
    // paint says which of the two the frame is waiting on — see
    // `core/perf_probe.dart`, and note this costs a null check in a normal
    // build and nothing else.
    final committed = wet == null;
    final sw = PerfProbe.mark(committed ? 'inkCommitted' : 'inkWet');
    for (final s in strokes) {
      _paintStroke(canvas, s, cache: true);
    }
    if (moving.isNotEmpty) {
      final shift = movingOffset?.value ?? Offset.zero;
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      for (final s in moving) {
        _paintStroke(canvas, s, cache: true, shift: shift);
      }
      canvas.restore();
    }
    // The wet stroke grows every sample — never cache it.
    if (wet != null) _paintStroke(canvas, wet!, cache: false);
    PerfProbe.done(committed ? 'inkCommitted' : 'inkWet', sw);
  }

  void _paintStroke(Canvas canvas, Stroke s,
      {required bool cache, Offset shift = Offset.zero}) {
    if (s.x.isEmpty) return;
    final base =
        s.colorHex == 'auto' ? autoFor(s, shift: shift) : colorFromHex(s.colorHex);
    final paint = Paint()
      ..color = base.withValues(alpha: s.opacity)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    if (s.tool == 'highlighter') {
      paint.blendMode = BlendMode.multiply;
    }
    if (!cache) {
      // The stroke under the pen: pieces, most of them solved once.
      for (final path in _wetPaths(s, _wetOutlines[s] ??= WetOutlineCache())) {
        canvas.drawPath(path, paint);
      }
      return;
    }
    final path = _outlines[s] ??= _outlineRange(s, 0, s.x.length);
    if (path == null) return;
    canvas.drawPath(path, paint);
  }

  /// Solve the outline of points `[from, to)` into a fillable path.
  static Path? _outlineRange(Stroke s, int from, int to) {
    final hasPressure = s.p.isNotEmpty;
    final points = [
      for (var i = from; i < to; i++)
        PointVector(s.x[i], s.y[i], hasPressure ? s.p[i] : 0.5),
    ];
    final outline = getStroke(
      points,
      options: StrokeOptions(
        size: s.size * (s.tool == 'highlighter' ? 3 : 1),
        thinning: s.tool == 'highlighter' ? 0.0 : 0.6,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: !hasPressure,
      ),
    );
    if (outline.isEmpty) return null;
    // Use dx/dy: getStroke's outline points are Offsets in some
    // perfect_freehand versions and PointVectors (an Offset subclass) in
    // others — dx/dy is the API that exists in both.
    final path = Path()..moveTo(outline.first.dx, outline.first.dy);
    for (final pt in outline.skip(1)) {
      path.lineTo(pt.dx, pt.dy);
    }
    return path..close();
  }

  /// **The wet stroke, solved once instead of once per sample.**
  ///
  /// A stroke under the pen repaints on every stylus sample, and every one of
  /// those repaints used to re-solve the outline of the WHOLE stroke: cost that
  /// grows with the stroke, on the one path that has to keep up with the pen.
  /// Reported as handwriting that lags on a long stroke on a busy page.
  ///
  /// The outline of the points behind the pen has stopped changing. `streamline`
  /// moves each point by a shrinking fraction of the ones after it, so once
  /// [_settleTail] points have arrived behind a point its outline is fixed to
  /// within a rounding error. So the settled part is solved once, in [_chunk]
  /// point pieces, and kept; only the last [_chunk] + [_settleTail] points are
  /// solved per frame. A 400-point stroke costs one ~48-point solve per sample
  /// instead of a 400-point one.
  ///
  /// Each piece is a closed outline with its own round caps, so neighbours
  /// overlap by about a pen radius. That is invisible for opaque ink, and it is
  /// why this runs only for it: a highlighter (multiply) or any stroke with an
  /// opacity would darken at every seam, so those keep the whole-stroke solve.
  static const int _chunk = 32;
  static const int _settleTail = 16;

  /// Keyed by the stroke object, like [_outlines]: the wet stroke is mutated in
  /// place between repaints, so its identity is the whole of its state.
  static final Expando<WetOutlineCache> _wetOutlines =
      Expando<WetOutlineCache>('inkWetOutline');

  static bool _chunkable(Stroke s) => s.tool != 'highlighter' && s.opacity >= 1.0;

  /// The paths that draw [s] as it stands: the settled pieces, then the live
  /// end. [c] carries what has already been solved between frames.
  static List<Path> _wetPaths(Stroke s, WetOutlineCache c) {
    final n = s.x.length;
    if (c.baked > n) {
      // The object was reused for a shorter stroke (an undo, a new line on the
      // same buffer): nothing it holds can be trusted.
      c.settled.clear();
      c.baked = 0;
    }
    if (!_chunkable(s) || n <= _chunk + _settleTail) {
      final whole = _outlineRange(s, 0, n);
      return whole == null ? const [] : [whole];
    }
    final tailFrom = n - _settleTail;
    while (c.baked + _chunk <= tailFrom) {
      // Two points of overlap, so a piece and the next share more than an
      // edge: `streamline` restarts at a piece's first point, and the overlap
      // keeps that slightly less-smoothed start inside the previous piece.
      final path =
          _outlineRange(s, c.baked < 2 ? 0 : c.baked - 2, c.baked + _chunk);
      if (path != null) c.settled.add(path);
      c.baked += _chunk;
    }
    final tail = _outlineRange(s, c.baked < 2 ? 0 : c.baked - 2, n);
    return [for (final p in c.settled) p, if (tail != null) tail];
  }

  /// Visible for tests: the pieces a wet stroke draws, with a cache the caller
  /// keeps across calls (the app keeps one per stroke).
  @visibleForTesting
  static List<Path> debugWetPaths(Stroke s, WetOutlineCache cache) =>
      _wetPaths(s, cache);

  @override
  bool shouldRepaint(covariant InkPainter old) =>
      old.wet != wet ||
      old.autoColor != autoColor ||
      old.overDocument != overDocument ||
      !_sameRects(old.documentRects, documentRects) ||
      old.strokes.length != strokes.length ||
      old.moving.length != moving.length ||
      old.movingOffset != movingOffset ||
      (strokes.isNotEmpty &&
          (!identical(old.strokes.first, strokes.first) ||
              !identical(old.strokes.last, strokes.last)));
}

/// What a wet stroke has already solved, carried between repaints.
///
/// One per stroke under the pen, held by [InkPainter]'s expando and dropped
/// with the stroke. `baked` is how many leading points [settled] covers.
@visibleForTesting
class WetOutlineCache {
  final List<Path> settled = [];
  int baked = 0;
}
