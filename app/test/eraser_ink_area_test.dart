// **A cut may remove ink. It may never add any.**
//
// Reported on 6e17b08: *"Eraser now way better than before"* then *"When I
// erase it pushed the lines"*, and later *"it bushes strokes"*. The recording
// measured at 30 fps shows the page holding MORE lit pixels after the cut than
// before it ever did, sustained across frames, with a thin line becoming a
// solid mass and thin ends becoming rounded blobs.
//
// The model-level tests in eraser_shift_test.dart already say the survivors
// keep their points, their size and their pressure channel. So if the page
// still gains ink, the gain is in how a fragment is PAINTED: the outline is
// solved per stroke, and a fragment is a stroke with two new ends. If those
// ends are capped and tapered like the ends of a whole stroke, every cut edge
// becomes a blob and a stroke cut into twelve pieces paints fatter than it did
// whole.
//
// So this measures the paint itself, with no gestures and no page: the same
// stroke, its outline before the cut and its fragments' outlines after, both
// counted in lit pixels.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/model/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Lit pixels the painter lays down for [strokes] on a fixed canvas.
  Future<int> paintedPixels(List<Stroke> strokes) async {
    const size = Size(400, 300);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & size);
    InkPainter(strokes, autoColor: const Color(0xFF000000))
        .paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.round(), size.height.round());
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    if (data == null) return 0;
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    var lit = 0;
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] > 8) lit++;
    }
    return lit;
  }

  /// A dense zigzag crossing the erase line, the shape the report describes:
  /// thin, fast, many crossings.
  Stroke zigzag({required bool withPressure, double size = 4}) => Stroke(
        tool: 'pen',
        colorHex: '#000000',
        size: size,
        x: [for (var i = 0; i <= 40; i++) 60.0 + i * 7],
        y: [for (var i = 0; i <= 40; i++) i.isEven ? 60.0 : 160.0],
        p: withPressure ? List<double>.filled(41, 0.5) : const [],
        t: [for (var i = 0; i <= 40; i++) i * 8],
      );

  for (final withPressure in [true, false]) {
    test('a cut paints less ink than the whole stroke, not more '
        '(${withPressure ? 'with' : 'without'} pressure)', () async {
      final whole = zigzag(withPressure: withPressure);
      final before = await paintedPixels([whole]);
      expect(before, greaterThan(0), reason: 'the stroke has to paint');

      final fragments = EraserService.sliceCapsule(
          whole, const Offset(60, 110), const Offset(340, 110), 20);
      expect(fragments.length, greaterThan(1),
          reason: 'the cut has to split the stroke for this to mean anything');

      final after = await paintedPixels(fragments);
      expect(after, lessThan(before),
          reason: 'cutting the stroke painted MORE ink than the whole stroke: '
              '$before lit pixels before, $after after. A cut removes points; '
              'if the page gains ink, the fragment ends are being capped or '
              'tapered like the ends of a whole stroke, and every cut edge '
              'becomes a blob');
    });
  }

  test('a cut through a thick stroke does not fatten it', () async {
    final whole = zigzag(withPressure: true, size: 40);
    final before = await paintedPixels([whole]);
    final fragments = EraserService.sliceCapsule(
        whole, const Offset(60, 110), const Offset(340, 110), 20);
    expect(fragments.length, greaterThan(1));
    final after = await paintedPixels(fragments);
    expect(after, lessThan(before),
        reason: 'the thick stroke gained ink from being cut: $before before, '
            '$after after');
  });
}
