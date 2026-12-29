/// **Committed ink, kept as pictures of itself.**
///
/// Reported: *"Openote lags when he makes strokes, more and more as he writes,
/// until he has to delete his notes or his writing to make drawing smooth
/// again."* The per-sample path was already fixed — the wet stroke has its own
/// layer and only its tail is solved — so what was left was the moment a stroke
/// ends. The committed layer is one `CustomPainter` over every stroke on the
/// page, so each pen lift made `shouldRepaint` true and Flutter re-recorded and
/// re-rasterised all N of them, on the raster thread, while the next stroke was
/// already arriving. On Windows the RepaintBoundary does not save it either: a
/// boundary caches a display list, and Skia's raster cache wants several
/// identical frames before it keeps a bitmap, which a page being written on
/// never gives it.
///
/// So the committed ink is rasterised here, once, into fixed tiles that are
/// then only *composited*: eight to twenty quads a frame, whatever the page
/// holds. A pen lift stamps the one or two tiles the new stroke touches and
/// leaves the rest alone.
///
/// **Two planes per tile, and that is not a detail.** A highlighter draws with
/// `BlendMode.multiply`, which is how it lets the text underneath show through.
/// Baked into the same transparent picture as the pen strokes it would multiply
/// against nothing, and compositing that picture onto the page with `srcOver`
/// would turn a highlighter over a PDF into a flat wash of colour. So
/// highlighters go on their own plane, drawn solid, and that plane is blitted
/// with `multiply` — which multiplies the page underneath, exactly as drawing
/// the stroke straight onto the canvas did.
///
/// Tiles are a fixed number of PHYSICAL pixels ([tilePx]) rather than a fixed
/// number of page units, so a tile is 1 MB at every zoom: at 8x a 512-page-px
/// tile would be a 4096 x 4096 texture. [maxBytes] caps the lot, evicting the
/// least recently used.
library;

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../model/models.dart';
import 'ink_painter.dart';

typedef InkTileKey = ({int tx, int ty});

/// One tile's rasters. Both are null until something is drawn on that tile.
class _Tile {
  _Tile(this.scale);

  /// The scale this tile was rasterised at. A tile at another scale is still
  /// correct ink, just the wrong resolution, so it is replaced lazily.
  final double scale;
  ui.Image? pen;
  ui.Image? highlighter;

  int get bytes {
    var n = 0;
    for (final i in [pen, highlighter]) {
      if (i != null) n += i.width * i.height * 4;
    }
    return n;
  }

  void dispose() {
    pen?.dispose();
    highlighter?.dispose();
    pen = null;
    highlighter = null;
  }
}

class InkTileCache extends ChangeNotifier {
  InkTileCache({this.tilePx = 512, this.maxBytes = 64 << 20});

  /// Every tile is this many PHYSICAL pixels square.
  final int tilePx;

  /// How much VRAM the rasters may hold in total.
  final int maxBytes;

  /// Discrete resolutions. A tile is rasterised at one of these, so zooming
  /// does not re-bake the page on every wheel notch: the existing tiles are
  /// scaled by the GPU until the zoom settles on a new bucket.
  static const List<double> buckets = [
    0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0,
  ];

  double _pixelScale = 1.0;

  /// Physical pixels per page unit that the tiles are being kept at.
  double get pixelScale => _pixelScale;

  /// Page units one tile covers, at the current scale.
  double get tileSpan => tilePx / _pixelScale;

  /// Bumped whenever the cached rasters stop being valid for the current
  /// scale, so an in-flight build can tell it has been overtaken.
  int get epoch => _epoch;
  int _epoch = 0;

  /// Insertion order is recency order: a hit is re-inserted at the end.
  final Map<InkTileKey, _Tile> _tiles = {};

  /// Asked for and not built yet. Kept so a paint can fall back to drawing the
  /// strokes of exactly those tiles instead of showing a hole.
  final Set<InkTileKey> _missing = {};

  /// Counted work, not timed work: how many tiles a whole bake has built and
  /// how many a commit has stamped. The point of the cache is that the second
  /// number is 1 to 4 whatever the page holds.
  @visibleForTesting
  int debugBakes = 0;
  @visibleForTesting
  int debugStamps = 0;

  @visibleForTesting
  int get cachedTiles => _tiles.length;

  @visibleForTesting
  int get cachedBytes => _tiles.values.fold(0, (n, t) => n + t.bytes);

  static double quantise(double scale) {
    var best = buckets.first;
    var bestGap = (scale - best).abs();
    for (final b in buckets) {
      final gap = (scale - b).abs();
      if (gap < bestGap) {
        best = b;
        bestGap = gap;
      }
    }
    return best;
  }

  InkTileKey keyOf(Offset pagePoint) => (
        tx: (pagePoint.dx / tileSpan).floor(),
        ty: (pagePoint.dy / tileSpan).floor(),
      );

  Rect rectOf(InkTileKey k) => Rect.fromLTWH(
      k.tx * tileSpan, k.ty * tileSpan, tileSpan, tileSpan);

  Iterable<InkTileKey> keysFor(Rect r) sync* {
    if (r.isEmpty || !r.isFinite) return;
    final x0 = (r.left / tileSpan).floor();
    final x1 = (r.right / tileSpan).floor();
    final y0 = (r.top / tileSpan).floor();
    final y1 = (r.bottom / tileSpan).floor();
    // A rect that spans half a page must not ask for a million tiles.
    if ((x1 - x0 + 1) * (y1 - y0 + 1) > 4096) return;
    for (var ty = y0; ty <= y1; ty++) {
      for (var tx = x0; tx <= x1; tx++) {
        yield (tx: tx, ty: ty);
      }
    }
  }

  /// The page-space rectangle a stroke can put ink on.
  static Rect inkRectOf(Stroke s) {
    final b = s.bounds();
    if (!b.minX.isFinite) return Rect.zero;
    final pad = s.size * (s.tool == 'highlighter' ? 3.0 : 1.0) + 4.0;
    return Rect.fromLTRB(
        b.minX - pad, b.minY - pad, b.maxX + pad, b.maxY + pad);
  }

  /// Change the raster resolution. Old tiles stay on screen (the GPU scales
  /// them) until they are replaced, so a zoom never flashes a blank page.
  void setPixelScale(double scale) {
    final q = quantise(scale.clamp(buckets.first, buckets.last));
    if (q == _pixelScale) return;
    _pixelScale = q;
    _epoch++;
    _missing.clear();
    notifyListeners();
  }

  bool _current(InkTileKey k) {
    final t = _tiles[k];
    return t != null && t.scale == _pixelScale;
  }

  /// **One stroke, stamped onto the tiles it touches.** O(tiles), never O(page).
  ///
  /// A tile that has not been built yet is left missing: it will be built from
  /// the whole stroke list on the next paint, which is cheaper and correct,
  /// and until then [paint] draws this stroke directly.
  void commitStroke(Stroke s, InkPainter style) {
    final keys = keysFor(inkRectOf(s)).toList();
    if (keys.isEmpty) return;
    final path = InkPainter.outlineFor(s);
    if (path == null) return;
    final highlighter = s.tool == 'highlighter';
    // Into its own plane a highlighter goes SOLID: the multiply that makes it
    // a highlighter belongs to compositing that plane onto the page, and
    // multiplying against the plane's own transparent pixels would only
    // darken its own edges.
    final paint = style.paintForStroke(s);
    if (highlighter) paint.blendMode = BlendMode.srcOver;
    var changed = false;
    for (final k in keys) {
      if (!_current(k)) {
        _missing.add(k);
        continue;
      }
      final tile = _tiles.remove(k)!;
      debugStamps++;
      final stamped = _stamp(tile, k, path, paint, highlighter);
      _put(k, stamped);
      changed = true;
    }
    if (changed || _missing.isNotEmpty) notifyListeners();
  }

  /// The tile with [path] added to it: the raster it already holds, plus the
  /// one new stroke. Recorded and rasterised now, so the stroke is committed
  /// in the same frame it left the pen.
  _Tile _stamp(_Tile tile, InkTileKey k, Path path, Paint paint, bool highlighter) {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(
        rec, Rect.fromLTWH(0, 0, tilePx.toDouble(), tilePx.toDouble()));
    final origin = rectOf(k).topLeft;
    final scale = tilePx / tileSpan; // == _pixelScale
    canvas.scale(scale, scale);
    canvas.translate(-origin.dx, -origin.dy);
    final existing = highlighter ? tile.highlighter : tile.pen;
    if (existing != null) {
      canvas.drawImageRect(
          existing,
          Rect.fromLTWH(0, 0, existing.width.toDouble(), existing.height.toDouble()),
          rectOf(k),
          Paint());
    }
    canvas.drawPath(path, paint);
    final picture = rec.endRecording();
    final image = picture.toImageSync(tilePx, tilePx);
    picture.dispose();
    final out = _Tile(tile.scale);
    // The other plane is carried over untouched.
    if (highlighter) {
      out.pen = tile.pen;
      tile.pen = null;
    } else {
      out.highlighter = tile.highlighter;
      tile.highlighter = null;
    }
    if (highlighter) {
      out.highlighter = image;
    } else {
      out.pen = image;
    }
    tile.dispose();
    return out;
  }

  void _put(InkTileKey k, _Tile t) {
    _tiles.remove(k)?.dispose();
    _tiles[k] = t;
    _missing.remove(k);
    _evict();
  }

  void _evict() {
    while (cachedBytes > maxBytes && _tiles.length > 1) {
      final oldest = _tiles.keys.first;
      _tiles.remove(oldest)?.dispose();
    }
  }

  /// Build every visible tile that is missing or at the wrong scale.
  ///
  /// [strokes] is the page's ink in paint order. A tile only draws the strokes
  /// that reach it, so a rebuilt tile costs its own ink and not the page's.
  void ensureVisible(
      Rect visible, List<Stroke> strokes, InkPainter style) {
    final want = keysFor(visible).toList();
    if (want.isEmpty) return;
    final scale = _pixelScale;
    for (final k in want) {
      if (_current(k)) continue;
      final tRect = rectOf(k);
      final rects = <Rect>[];
      final images = <ui.Image?>[];
      // One picture per plane: the pen strokes and the highlighters are baked
      // apart, because the highlighter plane is composited with `multiply` and
      // the pen plane is not. See the note at the top of this file.
      for (final highlighter in [false, true]) {
        final rec = ui.PictureRecorder();
        final canvas = Canvas(
            rec, Rect.fromLTWH(0, 0, tilePx.toDouble(), tilePx.toDouble()));
        canvas.scale(scale, scale);
        canvas.translate(-tRect.left, -tRect.top);
        var any = false;
        for (final s in strokes) {
          if ((s.tool == 'highlighter') != highlighter) continue;
          if (!tRect.overlaps(inkRectOf(s))) continue;
          final path = InkPainter.outlineFor(s);
          if (path == null) continue;
          final paint = style.paintForStroke(s);
          if (highlighter) paint.blendMode = BlendMode.srcOver;
          canvas.drawPath(path, paint);
          any = true;
        }
        final picture = rec.endRecording();
        final image = any ? picture.toImageSync(tilePx, tilePx) : null;
        picture.dispose();
        rects.add(tRect);
        images.add(image);
      }
      debugBakes++;
      final t = _Tile(scale);
      t.pen = images[0];
      t.highlighter = images[1];
      _put(k, t);
    }
  }

  /// Forget the tiles a change touched: an erase, a recolour, a moved stroke.
  void invalidateRect(Rect pageRect) {
    var changed = false;
    for (final k in keysFor(pageRect).toList()) {
      final old = _tiles.remove(k);
      if (old != null) {
        old.dispose();
        changed = true;
      }
      _missing.remove(k);
    }
    if (changed) notifyListeners();
  }

  /// Everything: a page switch, an undo, a theme change, a document change.
  void invalidateAll() {
    _epoch++;
    for (final t in _tiles.values) {
      t.dispose();
    }
    _tiles.clear();
    _missing.clear();
    notifyListeners();
  }

  /// Draw the committed ink for [visible]: cached tiles as blits, and the
  /// strokes of any tile that is not built yet drawn straight, so a page is
  /// never missing its own handwriting while a tile catches up.
  void paintInto(
    Canvas canvas,
    Rect visible,
    List<Stroke> strokes,
    InkPainter style, {
    List<Stroke> moving = const [],
    ValueListenable<Offset>? movingOffset,
  }) {
    ensureVisible(visible, strokes, style);
    final blit = Paint()..filterQuality = FilterQuality.low;
    final multiply = Paint()
      ..filterQuality = FilterQuality.low
      ..blendMode = BlendMode.multiply;
    final holes = <Rect>[];
    for (final k in keysFor(visible)) {
      final t = _tiles[k];
      if (t == null || t.scale != _pixelScale) {
        holes.add(rectOf(k));
        continue;
      }
      // A hit is a use: keep it at the warm end of the LRU.
      _tiles.remove(k);
      _tiles[k] = t;
      final rect = rectOf(k);
      if (t.pen != null) {
        canvas.drawImageRect(t.pen!, _full(t.pen!), rect, blit);
      }
      if (t.highlighter != null) {
        canvas.drawImageRect(t.highlighter!, _full(t.highlighter!), rect, multiply);
      }
    }
    if (holes.isNotEmpty) {
      for (final s in strokes) {
        final r = inkRectOf(s);
        if (!holes.any(r.overlaps)) continue;
        final path = InkPainter.outlineFor(s);
        if (path != null) canvas.drawPath(path, style.paintForStroke(s));
      }
    }
    if (moving.isNotEmpty) {
      final shift = movingOffset?.value ?? Offset.zero;
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      for (final s in moving) {
        final path = InkPainter.outlineFor(s);
        if (path != null) {
          canvas.drawPath(path, style.paintForStroke(s, shift: shift));
        }
      }
      canvas.restore();
    }
  }

  static Rect _full(ui.Image i) =>
      Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

  @override
  void dispose() {
    for (final t in _tiles.values) {
      t.dispose();
    }
    _tiles.clear();
    _missing.clear();
    super.dispose();
  }
}

/// The committed ink layer: the cache's tiles, the strokes of any tile that is
/// still catching up, and the ink a drag is carrying.
class CommittedInkPainter extends CustomPainter {
  CommittedInkPainter({
    required this.cache,
    required this.visible,
    required this.strokes,
    required this.style,
    this.moving = const [],
    this.movingOffset,
  }) : super(
            repaint: movingOffset == null
                ? cache
                : Listenable.merge([cache, movingOffset]));

  final InkTileCache cache;

  /// The part of the page on screen, in page units.
  final Rect visible;

  /// Every committed stroke on the page, in paint order.
  final List<Stroke> strokes;

  /// An empty painter, kept only for its colours: the tile cache draws with
  /// the same `paintForStroke` the committed layer always did, so a stroke
  /// cannot change colour by being baked.
  final InkPainter style;

  final List<Stroke> moving;
  final ValueListenable<Offset>? movingOffset;

  @override
  void paint(Canvas canvas, Size size) =>
      cache.paintInto(canvas, visible, strokes, style,
          moving: moving, movingOffset: movingOffset);

  /// What an `auto` stroke of this layer resolves to — the theme's ink, or the
  /// document's ink where the stroke sits on a picture or a PDF. Asked of the
  /// layer rather than of [style], whose own stroke list is empty.
  Color autoFor(Stroke s) => style.autoFor(s);

  @override
  bool shouldRepaint(covariant CommittedInkPainter old) =>
      old.cache != cache ||
      old.visible != visible ||
      old.moving.length != moving.length ||
      old.movingOffset != movingOffset ||
      old.style.autoColor != style.autoColor ||
      old.style.overDocument != style.overDocument ||
      !identical(old.style.documentRects, style.documentRects) ||
      old.strokes.length != strokes.length ||
      (strokes.isNotEmpty &&
          (!identical(old.strokes.first, strokes.first) ||
              !identical(old.strokes.last, strokes.last)));
}
