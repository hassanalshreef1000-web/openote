import 'dart:math' as math;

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

  /// How many outlines this process has solved, for the cost measurement in
  /// `ink_page_cost_test.dart`. A repaint of a cached stroke solves nothing, so
  /// this counts exactly the work a frame (or an erase sample) added.
  @visibleForTesting
  static int outlineSolves = 0;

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
    if (wet != null) {
      _paintStroke(canvas, wet!, cache: false);
      // Diagnostic only: how old the newest point drawn in this frame is. A
      // null check and a subtraction in a normal build. See [PerfProbe].
      PerfProbe.drewSample();
    }
    PerfProbe.done(committed ? 'inkCommitted' : 'inkWet', sw);
  }

  /// **The paint a stroke draws with.** One place, so the settled wet layer,
  /// the live end and the committed layer cannot disagree about the colour,
  /// the opacity or the blend mode of one stroke.
  Paint paintForStroke(Stroke s, {Offset shift = Offset.zero}) {
    final base =
        s.colorHex == 'auto' ? autoFor(s, shift: shift) : colorFromHex(s.colorHex);
    final paint = Paint()
      ..color = base.withValues(alpha: s.opacity)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    if (s.tool == 'highlighter') {
      paint.blendMode = BlendMode.multiply;
    }
    return paint;
  }

  void _paintStroke(Canvas canvas, Stroke s,
      {required bool cache, Offset shift = Offset.zero}) {
    if (s.x.isEmpty) return;
    final paint = paintForStroke(s, shift: shift);
    if (!cache) {
      // **The live end only.** What has settled is drawn by its own layer
      // ([WetSettledLayer]) and is not redrawn per sample; this layer pays
      // for the tail and nothing else, whatever the stroke's length.
      final tail = _wetTail(s, cacheFor(s));
      if (tail != null) canvas.drawPath(tail, paint);
      return;
    }
    final path = _outlines[s] ??= _outlineRange(s, 0, s.x.length);
    if (path == null) return;
    canvas.drawPath(path, paint);
  }

  /// **The options every solve of [s] uses, in one place.**
  ///
  /// The eraser solves a stroke with these before it cuts it
  /// ([EraserService.frozenGeometry] is the caller), and the painter solves it
  /// with these when it draws it. Two copies of these numbers would drift, and
  /// the drift would be ink: the cut would freeze one centreline and the
  /// painter would draw another.
  static StrokeOptions optionsFor(Stroke s) => StrokeOptions(
        size: s.size * (s.tool == 'highlighter' ? 3 : 1),
        thinning: s.tool == 'highlighter' ? 0.0 : 0.6,
        // **The outline pass decimates vertices** by a minimum distance of
        // `(size * smoothing)^2`, keeping the running `pl`/`pr` from one point
        // to the next - so a piece of a stroke decimates a different subset of
        // them than the whole stroke did, and the polygon's edges shift along
        // the whole piece. At zero the filter keeps every vertex, which depends
        // on nothing but the points themselves, so a cut cannot change the
        // decimation. Measured on a curved stroke, this is the bulk of the
        // movement that survived the frozen centreline.
        smoothing: s.streamlined ? 0.0 : 0.5,
        // A stroke the eraser has cut carries the positions this solver
        // produced ([Stroke.streamlined]); streamline 0 keeps them exactly
        // there. Solving a fragment with the usual 0.5 would pull every point
        // of it toward the fragment's own first point - that is the ink moving
        // under the eraser.
        streamline: s.streamlined ? 0.0 : 0.5,
        simulatePressure: s.p.isEmpty,
      );

  /// The pressure at each point of [s], as [optionsFor] reads it.
  static double _pressureAt(Stroke s, int i) =>
      i < s.p.length ? s.p[i] : 0.5;

  /// The points [s] is drawn through, as the outline solver sees them: the
  /// same points, after `streamline` has interpolated each one toward the one
  /// before it.
  static List<StrokePoint> solvedPoints(Stroke s) {
    final points = [
      for (var i = 0; i < s.x.length; i++)
        PointVector(s.x[i], s.y[i], _pressureAt(s, i)),
    ];
    // A stroke whose points are already the solved centreline is not solved
    // again: its points ARE the answer, and running the guard over them a
    // second time would drop the ones a previous cut already kept.
    return s.streamlined
        ? _solvedStrokePoints(points)
        : getStrokePoints(points, options: optionsFor(s));
  }

  /// **The width channel the outline pass will use, one pressure per solved
  /// point.**
  ///
  /// A stroke with a pressure channel already has it. A stroke WITHOUT one has
  /// its pressure simulated, from each point's distance and the previous
  /// point's simulated pressure, seeded with a running average over the first
  /// ten - so the widths a fragment gets depend on where the fragment starts,
  /// and a cut would change the width of the ink it leaves behind. The eraser
  /// asks for these once and stores them as the fragment's pressure channel.
  ///
  /// Copied from perfect_freehand's `getStrokeOutlinePoints` (MIT), which is
  /// the only way to get the numbers out: the package's
  /// `rememberSimulatedPressure` asserts `isComplete`, and the painter does not
  /// draw complete strokes.
  static List<double> paintedPressures(Stroke s, List<StrokePoint> solved) {
    if (solved.isEmpty) return const [];
    if (s.p.isNotEmpty) return [for (final q in solved) q.pressure];
    final size = optionsFor(s).size;
    var smoothed = solved.first.pressure;
    for (final q in solved.take(math.min(10, solved.length - 1))) {
      smoothed = (smoothed + q.simulatePressure(smoothed, size)) / 2;
    }
    var prev = smoothed;
    final out = <double>[];
    for (final q in solved) {
      prev = q.simulatePressure(prev, size);
      out.add(prev);
    }
    return out;
  }

  /// **The StrokePoints the outline pass is handed for points that are already
  /// the solved centreline.**
  ///
  /// `getStrokePoints` does two things a fragment must not have done to it
  /// again: it interpolates every point toward the one before it (streamline,
  /// zero here, so it is a no-op) and it DROPS points until the running length
  /// reaches `size` - a guard that resets at a piece's first point, so every
  /// interior point within `size` pixels of a cut was being dropped and a
  /// curved survivor's start was straightened into a chord. This builds the
  /// same StrokePoints without the guard: vector from the previous point,
  /// running length accumulated, and the first point's vector taken from the
  /// second, exactly as the package does for a first point.
  static List<StrokePoint> _solvedStrokePoints(List<PointVector> pts) {
    if (pts.isEmpty) return const [];
    final out = <StrokePoint>[
      StrokePoint(
        point: pts.first,
        updatePressure: null,
        distance: 0,
        vector: PointVector.zero,
        runningLength: 0,
      ),
    ];
    var running = 0.0;
    for (var i = 1; i < pts.length; i++) {
      final prev = out.last;
      final d = pts[i].distanceTo(prev.point);
      running += d;
      out.add(StrokePoint(
        point: pts[i],
        updatePressure: null,
        distance: d,
        vector: pts[i].unitVectorTo(prev.point),
        runningLength: running,
      ));
    }
    out.first.vector = out.length > 1 ? out[1].vector : PointVector.zero;
    return out;
  }

  /// Solve the outline of points `[from, to)` into a fillable path.
  static Path? _outlineRange(Stroke s, int from, int to) {
    outlineSolves++;
    final points = [
      for (var i = from; i < to; i++)
        PointVector(s.x[i], s.y[i], _pressureAt(s, i)),
    ];
    final outline = s.streamlined
        ? getStrokeOutlinePoints(_solvedStrokePoints(points),
            options: optionsFor(s))
        : getStroke(points, options: optionsFor(s));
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
  /// The live end of [s]: everything behind [WetOutlineCache.baked] is already
  /// in [WetOutlineCache.settledPath] and must not be drawn twice.
  static Path? _wetTail(Stroke s, WetOutlineCache c) {
    final n = s.x.length;
    if (!_chunkable(s) || c.settledPath == null) return _outlineRange(s, 0, n);
    // Two points of overlap with the last settled piece, so the seam is inside
    // ink rather than beside it: `streamline` restarts at a range's first
    // point, and the overlap keeps that slightly less-smoothed start covered.
    return _outlineRange(s, c.baked < 2 ? 0 : c.baked - 2, n);
  }

  /// Visible for tests: what a wet stroke draws, settled part first, with a
  /// cache the caller keeps across calls (the app keeps one per stroke).
  @visibleForTesting
  static List<Path> debugWetPaths(Stroke s, WetOutlineCache cache) {
    cache.bake(s);
    final settled = cache.settledPath;
    final tail = _wetTail(s, cache);
    return [if (settled != null) settled, if (tail != null) tail];
  }

  /// The cache that belongs to [s], made on first ask.
  ///
  /// Public because the settled layer in `page_canvas.dart` draws from the same
  /// cache the painter bakes into, and there can only be one of them.
  static WetOutlineCache cacheFor(Stroke s) =>
      _wetOutlines[s] ??= WetOutlineCache();

  /// **Committed ink is drawn in pieces too.**
  ///
  /// The wet layer draws each baked piece in a layer of its own, so a bake
  /// costs the piece instead of the stroke (see [WetSettledLayer]). The
  /// committed layer had the same shape of problem one step later: one path per
  /// stroke in one layer, so any change that invalidated the layer re-rasterised
  /// every stroke on the page - including the stroke that was just committed,
  /// solved again from scratch even though the pen had already solved it in
  /// pieces.
  ///
  /// So a committed stroke is drawn as the same kind of pieces, each in its own
  /// layer at the piece's own bounds ([CommittedInkLayer]). This is where those
  /// paths come from: solved once per stroke object, in [_chunk] point ranges
  /// with the same two points of overlap the wet cache uses, so the seams are
  /// inside ink. Only opaque ink is chunked - a highlighter (multiply) or any
  /// stroke with an opacity would darken at every seam - and a short stroke is
  /// one piece, so a page of short marks stays one layer per mark.
  static final Expando<List<Path>> _committedPieces =
      Expando<List<Path>>('inkCommittedPieces');

  /// The pieces [s] draws as committed ink, solved on first ask.
  static List<Path> committedPieces(Stroke s) {
    final hit = _committedPieces[s];
    if (hit != null) return hit;
    final n = s.x.length;
    final out = <Path>[];
    if (n == 0) return _committedPieces[s] = out;
    if (!_chunkable(s) || n <= _chunk * 2) {
      final whole = _outlineRange(s, 0, n);
      if (whole != null) out.add(whole);
    } else {
      for (var from = 0; from < n; from += _chunk) {
        final piece =
            _outlineRange(s, from < 2 ? 0 : from - 2, math.min(n, from + _chunk));
        if (piece != null) out.add(piece);
      }
    }
    return _committedPieces[s] = out;
  }

  /// **Take the pieces the pen already solved.**
  ///
  /// Committing a stroke decodes it from the block's JSON into a new [Stroke]
  /// object, so the wet cache - keyed by object identity - does not follow it,
  /// and the committed layer would solve a 10,000-point stroke again from
  /// nothing at the exact moment the pen lifts. The points are the same points,
  /// so the pieces the pen solved are the pieces this stroke draws: hand them
  /// over, and finish the tail the wet cache deliberately leaves live.
  static void adoptWetPieces(Stroke s, WetOutlineCache c) {
    if (_committedPieces[s] != null || !_chunkable(s)) return;
    if (c.baked <= 0 || c.pieces.isEmpty) return;
    final n = s.x.length;
    if (n == 0) return;
    final out = List<Path>.of(c.pieces);
    final from = c.baked < 2 ? 0 : c.baked - 2;
    if (from < n) {
      final rest = _outlineRange(s, from, n);
      if (rest != null) out.add(rest);
    }
    _committedPieces[s] = out;
  }

  /// Visible for tests: what a committed stroke is drawn in, and how many
  /// solves that took.
  @visibleForTesting
  static List<Path> debugCommittedPieces(Stroke s) => committedPieces(s);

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
class WetOutlineCache extends ChangeNotifier {
  /// **The settled ink, as one path.**
  ///
  /// One path rather than a list of pieces, because of what draws it: the
  /// settled part gets its own repaint boundary in `page_canvas.dart`, so a
  /// pen sample no longer re-rasterises the whole scribble - it only asks this
  /// layer to composite, and the layer is only invalidated when a piece
  /// actually bakes. A full-page dense stroke therefore costs the same per
  /// sample as a short one.
  ///
  /// The pieces still overlap by two points where they are solved (see
  /// [_wetTail]), and `addPath` keeps that overlap: the union is one shape.
  Path? settledPath;

  /// **The settled ink as the pieces it was solved in.**
  ///
  /// Each bake solves one chunk and appends it here. Drawing from this list -
  /// one small layer per piece - keeps a bake's raster cost at O(chunk) instead
  /// of O(stroke). The union path above is still built because tests and the
  /// tail's overlap rely on it, but nothing rasterises it any more.
  final List<Path> pieces = [];

  /// How many leading points [settledPath] covers.
  int baked = 0;

  /// **Bake every piece that is now settled.**
  ///
  /// Called when a point arrives, never during paint: notifying listeners from
  /// inside `paint` would ask for a repaint of a layer that is already being
  /// painted. That is the one ordering rule this class has.
  void bake(Stroke s) {
    final n = s.x.length;
    var changed = false;
    if (baked > n) {
      // The object was reused for a shorter stroke (an undo, a new line on the
      // same buffer): nothing it holds can be trusted.
      settledPath = null;
      pieces.clear();
      baked = 0;
      changed = true;
    }
    if (InkPainter._chunkable(s)) {
      final tailFrom = n - InkPainter._settleTail;
      while (baked + InkPainter._chunk <= tailFrom) {
        final piece = InkPainter._outlineRange(
            s, baked < 2 ? 0 : baked - 2, baked + InkPainter._chunk);
        if (piece != null) {
          (settledPath ??= Path()).addPath(piece, Offset.zero);
          pieces.add(piece);
          changed = true;
        }
        baked += InkPainter._chunk;
      }
    }
    if (changed) notifyListeners();
  }
}

/// **The settled ink of the stroke under the pen, one small layer per piece.**
///
/// The wet layer used to draw the whole stroke on every sample, so the pieces
/// were solved once and DRAWN once per sample - sixty filled antialiased paths
/// on a page-long scribble, every hundredth of a second. Giving the settled ink
/// its own repaint boundary fixed the per-sample drawing, but it left the whole
/// stroke as ONE path in ONE layer, so every bake invalidated that layer and
/// re-rasterised all of it. Measured, one continuous stroke: 5.5 ms at 500
/// points, 19.6 at 2,000, 37.6 at 5,000 and 66.8 at 10,000 - redone every 32
/// points while the pen moved. That is the hitch a single long stroke produces
/// and hundreds of short ones do not, because each of those paths is tiny.
///
/// So each piece is its own layer, positioned at the piece's own bounds. A bake
/// now rasterises the piece that just baked and nothing else: O(chunk) instead
/// of O(stroke). The pieces are the same solved outlines, and their union is
/// the same ink, so nothing about the drawing changes - which the pinned pixel
/// residuals in `eraser_pixel_test.dart` and `eraser_curve_pixel_test.dart`
/// check.
class WetSettledLayer extends StatelessWidget {
  const WetSettledLayer({
    super.key,
    required this.stroke,
    required this.cache,
    required this.autoColor,
    required this.documentRects,
    required this.overDocument,
  });

  /// The stroke being drawn, or null when nothing is under the pen.
  final Stroke? stroke;

  /// Its cache - the same object the wet layer bakes into.
  final WetOutlineCache? cache;

  final Color autoColor;
  final List<Rect> documentRects;
  final Color? overDocument;

  @override
  Widget build(BuildContext context) {
    final s = stroke;
    final c = cache;
    if (s == null || c == null || s.x.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: c,
      builder: (_, __) {
        // One paint for every piece: the colour a stroke draws with is decided
        // once, so the pieces cannot disagree with the live end.
        final paint = InkPainter(const <Stroke>[],
                autoColor: autoColor,
                documentRects: documentRects,
                overDocument: overDocument)
            .paintForStroke(s);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < c.pieces.length; i++)
              _InkPiece(
                key: ValueKey<int>(i),
                piece: c.pieces[i],
                paint: paint,
              ),
          ],
        );
      },
    );
  }
}

/// **The committed ink of a page, one layer per piece.**
///
/// The committed layer used to be one `InkPainter` drawing one path per stroke
/// into one layer. That layer is cached, so drawing does not pay for it - but
/// anything that invalidates it pays for the WHOLE page: every stroke is
/// re-issued as a `drawPath` and re-rasterised, and a stroke that has just been
/// committed is solved from scratch at the same moment. On a page carrying one
/// very long stroke that is the pen-up pause; on a page of hundreds of marks it
/// is every erase sample and every undo.
///
/// So each stroke is drawn as the pieces it was solved in
/// ([InkPainter.committedPieces]), each piece in its own repaint boundary at its
/// own bounds. A change to one stroke then invalidates that stroke's pieces and
/// nothing else, and the cost of the frame follows what changed rather than what
/// the page contains.
///
/// Strokes a drag is carrying are NOT drawn here: their coordinates are not
/// rewritten per sample, so they are drawn shifted by the drag at paint time, on
/// a layer of their own (see `page_canvas.dart`).
class CommittedInkLayer extends StatelessWidget {
  const CommittedInkLayer({
    super.key,
    required this.strokes,
    required this.autoColor,
    required this.documentRects,
    required this.overDocument,
  });

  final List<Stroke> strokes;
  final Color autoColor;
  final List<Rect> documentRects;
  final Color? overDocument;

  @override
  Widget build(BuildContext context) {
    if (strokes.isEmpty) return const SizedBox.shrink();
    // **A page with blended ink keeps the single layer it has always had.**
    //
    // `multiply` blends with what is already on the canvas, and a repaint
    // boundary is exactly the thing that can cut a stroke off from the ink it
    // was blending with: a highlighter in a layer of its own would stop
    // darkening the writing under it and start covering it. So the piece layers
    // are used only where nothing blends - opaque pen ink, which is the ink that
    // makes a page heavy - and a page carrying a highlighter or any stroke with
    // an opacity is drawn exactly as before, one path per stroke in one layer.
    final allOpaque =
        strokes.every((s) => s.tool != 'highlighter' && s.opacity >= 1.0);
    if (!allOpaque) {
      return CustomPaint(
        size: Size.zero,
        painter: InkPainter(strokes,
            autoColor: autoColor,
            documentRects: documentRects,
            overDocument: overDocument),
      );
    }
    // One painter for the whole layer, used only to ask what paint each stroke
    // draws with - so the pieces cannot disagree with the wet layer about the
    // colour, the opacity or the blend mode of one stroke.
    final ink = InkPainter(const <Stroke>[],
        autoColor: autoColor,
        documentRects: documentRects,
        overDocument: overDocument);
    // **Zero by zero, because this layer is positioned and not sized.** The page
    // gives it `Positioned(left: 0, top: 0)`, which hands a child unbounded
    // constraints - and a `Stack` whose children are all positioned has no size
    // of its own to fall back on and asserts. The pieces carry their own bounds
    // and paint outside these zero pixels (`Clip.none`), exactly as the one path
    // this layer replaced painted a whole page from a zero-sized painter.
    return SizedBox(
      width: 0,
      height: 0,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final s in strokes) ..._piecesOf(s, ink),
        ],
      ),
    );
  }

  /// One stroke's pieces, each its own layer.
  List<Widget> _piecesOf(Stroke s, InkPainter ink) {
    final pieces = InkPainter.committedPieces(s);
    if (pieces.isEmpty) return const <Widget>[];
    final paint = ink.paintForStroke(s);
    return [
      for (var i = 0; i < pieces.length; i++)
        _InkPiece(
          key: ValueKey<String>('${s.id}/$i'),
          piece: pieces[i],
          paint: paint,
        ),
    ];
  }
}

/// One solved piece of ink, in a layer of its own, sized to the piece.
class _InkPiece extends StatelessWidget {
  const _InkPiece({super.key, required this.piece, required this.paint});

  final Path piece;
  final Paint paint;

  @override
  Widget build(BuildContext context) {
    // A pixel of slack: the outline's own edge is antialiased, and a layer
    // clipped exactly to the path's bounds would shave that fringe off.
    final b = piece.getBounds().inflate(1);
    return Positioned(
      left: b.left,
      top: b.top,
      width: b.width,
      height: b.height,
      child: RepaintBoundary(
        child: CustomPaint(
          size: b.size,
          painter: _InkPiecePainter(piece, paint, b.topLeft),
        ),
      ),
    );
  }
}

class _InkPiecePainter extends CustomPainter {
  const _InkPiecePainter(this.piece, this.ink, this.origin);

  final Path piece;

  /// Named `ink` rather than `paint`: a field called `paint` cannot live beside
  /// `CustomPainter.paint`, which is the method that draws this.
  final Paint ink;
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(-origin.dx, -origin.dy);
    canvas.drawPath(piece, ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InkPiecePainter old) =>
      !identical(old.piece, piece) || old.ink.color != ink.color;
}
