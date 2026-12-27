// **Nothing a cut leaves behind may paint inside the band the eraser cleared.**
//
// Reported on 6e17b08: *"Eraser now way better than before"* then *"When I
// erase it pushed the lines"*, later *"it bushes strokes"*, and his own reading
// *"the app can't separate the stroke from the erased part"*. The recordings
// show a thin line becoming a solid mass with a hair fringe after a cut.
//
// The model tests in eraser_shift_test.dart say the survivors keep their
// points, their size and their pressure channel, and they pass. So the ink that
// comes back is not the geometry: it is the PAINT. A stroke's outline is filled
// with a round cap at every end, a fragment is a stroke with two new ends, and a
// cap of radius half the stroke width sits half a stroke width PAST the last
// point - which, when the last point is on the cut, is half a stroke width
// inside the band.
//
// So this measures the promise directly: paint the fragments, and count the lit
// pixels that land inside the band. There must be none, at any stroke width.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sweepY = 150.0;
  const sweepFrom = 40.0;
  const sweepTo = 360.0;

  /// A dense zigzag crossing the erase line many times, the shape the report
  /// describes: thin, fast, and every crossing leaves fragments.
  Stroke zigzag({required bool withPressure, double size = 4}) => Stroke(
        tool: 'pen',
        colorHex: '#000000',
        size: size,
        x: [for (var i = 0; i <= 40; i++) 40.0 + i * 8],
        y: [for (var i = 0; i <= 40; i++) i.isEven ? 20.0 : 280.0],
        p: withPressure ? List<double>.filled(41, 0.5) : const [],
        t: [for (var i = 0; i <= 40; i++) i * 8],
      );

  /// Lit pixels whose centre lies inside the band, to the ink's edge.
  Future<int> litInsideBand(List<Stroke> strokes, double bandHalfWidth) async {
    const size = Size(400, 300);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & size);
    InkPainter(strokes, autoColor: const Color(0xFF000000)).paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.round(), size.height.round());
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    if (data == null) return 0;
    final bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final w = size.width.round();
    var lit = 0;
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] <= 8) continue;
      final px = ((i - 3) ~/ 4) % w;
      final py = ((i - 3) ~/ 4) ~/ w;
      if (px < sweepFrom || px > sweepTo) continue;
      if ((py - sweepY).abs() < bandHalfWidth) lit++;
    }
    return lit;
  }

  for (final withPressure in [true, false]) {
    test('a cut leaves no ink inside the band '
        '(${withPressure ? 'with' : 'without'} pressure)', () async {
      const radius = 20.0;
      const strokeSize = 4.0;
      final whole = zigzag(withPressure: withPressure, size: strokeSize);

      // The band, measured to the ink's edge: what the eraser promises.
      final bandHalfWidth =
          radius + EraserService.halfWidth(whole) - 1.0;

      final fragments = EraserService.sliceCapsule(
          whole, const Offset(sweepFrom, sweepY), const Offset(sweepTo, sweepY),
          radius);
      expect(fragments.length, greaterThan(1),
          reason: 'the cut has to split the stroke for this to mean anything');

      final lit = await litInsideBand(fragments, bandHalfWidth);
      expect(lit, 0,
          reason: 'the fragments paint $lit pixel(s) inside the band the '
              'eraser cleared. The cut stops the centre line at the edge; the '
              'outline then puts a cap half a stroke width past it, and that '
              'cap is the ink that fills the gap back in');
    });
  }

  test('a cut through a thick stroke leaves no ink inside the band', () async {
    // **A 12-wide eraser, not a 40-wide one.** This zigzag's own centreline is
    // solved with `streamline` 0.5, which collapses a 40-wide stroke's
    // 260-tall zigzag into a band about 180 tall - so a 40-wide eraser's reach
    // (radius + two half widths = 80 either side) covers the whole stroke and
    // leaves nothing to measure. The promise below is about the CAP, and it
    // needs a cut that leaves ink on both sides to say anything at all.
    const radius = 12.0;
    const strokeSize = 40.0;
    final whole = zigzag(withPressure: true, size: strokeSize);
    final bandHalfWidth = radius + EraserService.halfWidth(whole) - 1.0;

    final fragments = EraserService.sliceCapsule(
        whole, const Offset(sweepFrom, sweepY), const Offset(sweepTo, sweepY),
        radius);
    expect(fragments.length, greaterThan(1));

    final lit = await litInsideBand(fragments, bandHalfWidth);
    expect(lit, 0,
        reason: 'a 40-wide stroke cut by a 12-wide eraser paints $lit '
            'pixel(s) inside the band. On a stroke this thick the cap is '
            'twenty page units, which is the whole reason his erasing looked '
            'like it was pushing the lines rather than taking them');
  });
}
