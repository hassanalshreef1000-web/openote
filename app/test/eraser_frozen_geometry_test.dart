// **A cut moves no ink, and this is the contract that makes that true.**
//
// `eraser_pixel_test.dart` is the measurement: it renders the ink before and
// after a sweep and refuses any pixel that was not ink before. It caught the
// survivors of a cut being re-solved from their own first point - the outline
// solver's `streamline` interpolates every point toward the one before it, so a
// subsequence solved on its own lands somewhere else, and the ink moved under
// the eraser ("it is still pushed").
//
// The fix is that the eraser cuts the SOLVED centreline and marks the fragments
// [Stroke.streamlined], which is what stops the painter solving them again.
// These tests pin the three things that could quietly undo it: a fragment that
// forgets the flag, a fragment whose points are not on the centreline it was
// cut from, and a flag that does not survive being saved.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/ink/ink_codec.dart';
import 'package:openote/model/models.dart';

Stroke _zigzag({double size = 5, bool pressure = true}) => Stroke(
      tool: 'pen',
      colorHex: '#000000',
      size: size,
      x: [for (var i = 0; i <= 24; i++) 100.0 + (i.isEven ? 0 : 40)],
      y: [for (var i = 0; i <= 24; i++) i.isEven ? 80.0 : 240.0],
      p: pressure ? List<double>.filled(25, 0.5) : const [],
      t: [for (var i = 0; i <= 24; i++) i * 8],
    );

/// Distance from [p] to the polyline of [s], for the assertions only.
double _offCentreline(Stroke s, Offset p) {
  var best = double.infinity;
  for (var i = 0; i + 1 < s.x.length; i++) {
    final a = Offset(s.x[i], s.y[i]);
    final b = Offset(s.x[i + 1], s.y[i + 1]);
    final abx = b.dx - a.dx, aby = b.dy - a.dy;
    final len2 = abx * abx + aby * aby;
    final t = len2 <= 1e-12
        ? 0.0
        : (((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / len2).clamp(0.0, 1.0);
    final d = (p - Offset(a.dx + abx * t, a.dy + aby * t)).distance;
    if (d < best) best = d;
  }
  return best;
}

void main() {
  test('a cut hands back the solved centreline, marked as solved', () {
    for (final pressure in [true, false]) {
      final ink = _zigzag(pressure: pressure);
      final out =
          EraserService.sliceCapsule(ink, const Offset(40, 150), const Offset(400, 150), 12);
      expect(out, isNotEmpty);
      expect(identical(out.length == 1 ? out.first : null, ink), isFalse,
          reason: 'the sweep crosses the stroke, so it must be cut');
      for (final f in out) {
        expect(f.streamlined, isTrue,
            reason: 'a fragment the painter re-solves is a fragment that moves');
        expect(f.p.length, f.x.length,
            reason: 'the widths have to travel with the positions');
        expect(f.t.length, f.x.length);
      }
    }
  });

  test('every fragment point is on the centreline it was cut from', () {
    final ink = _zigzag();
    final frozen = EraserService.frozenGeometry(ink);
    expect(frozen.streamlined, isTrue);
    final out =
        EraserService.sliceCapsule(ink, const Offset(40, 150), const Offset(400, 150), 12);
    for (final f in out) {
      for (var i = 0; i < f.x.length; i++) {
        expect(_offCentreline(frozen, Offset(f.x[i], f.y[i])), lessThan(1e-6),
            reason: 'point $i of a fragment is off the ink it came from');
      }
    }
  });

  test('a second cut does not move the first cut\'s survivors', () {
    final ink = _zigzag();
    final once =
        EraserService.sliceCapsule(ink, const Offset(40, 150), const Offset(400, 150), 12);
    for (final f in once) {
      final twice =
          EraserService.sliceCapsule(f, const Offset(40, 200), const Offset(400, 200), 12);
      if (twice.length == 1 && identical(twice.first, f)) continue;
      for (final g in twice) {
        expect(g.streamlined, isTrue);
        for (var i = 0; i < g.x.length; i++) {
          expect(_offCentreline(f, Offset(g.x[i], g.y[i])), lessThan(1e-6),
              reason: 'a re-cut moved ink that the first cut had already left');
        }
      }
    }
  });

  test('the flag survives the ink blob and the stroke JSON', () {
    final ink = _zigzag();
    final out =
        EraserService.sliceCapsule(ink, const Offset(40, 150), const Offset(400, 150), 12);
    final blob = InkCodec.encode(out, originX: 0, originY: 0);
    final back = InkCodec.decode(blob, originX: 0, originY: 0);
    expect(back.length, out.length);
    for (var i = 0; i < out.length; i++) {
      expect(back[i].streamlined, isTrue, reason: 'stroke $i lost the flag');
    }
    final json = out.first.toJson();
    expect(json['streamlined'], isTrue);
    expect(Stroke.fromJson(json).streamlined, isTrue);
    // And an ordinary stroke stays ordinary, so nothing else changes shape.
    expect(_zigzag().toJson().containsKey('streamlined'), isFalse);
  });

  test('a stroke that was never cut is drawn with the solver it always was', () {
    final ink = _zigzag();
    expect(ink.streamlined, isFalse);
    expect(InkPainter.optionsFor(ink).streamline, 0.5);
    expect(InkPainter.optionsFor(EraserService.frozenGeometry(ink)).streamline, 0.0);
  });
}
