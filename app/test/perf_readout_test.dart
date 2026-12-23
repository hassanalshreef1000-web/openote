// **The frame readout, and the cap on a PDF page's pixels.**
//
// The readout exists so a report of "it lags" can come back with numbers
// without an instrumented installer, which means two things have to hold: it
// costs nothing while it is off, and switching it on at run time really does
// start the measuring. And the PDF cap is what stops one large page becoming a
// texture the compositor fights with under the pen, so the arithmetic that
// decides it is pinned here rather than trusted.
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/core/perf_probe.dart';
import 'package:openote/media/pdf_pages.dart';

void main() {
  // `setRuntime` starts the frame-timing callback, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => PerfProbe.setRuntime(false));

  test('off, the probe measures nothing', () {
    expect(kPerfProbe, isFalse,
        reason: 'the test build passes no --dart-define=OPENOTE_PERF');
    expect(PerfProbe.enabled, isFalse);
    expect(PerfProbe.mark('inkWet'), isNull);
    expect(PerfProbe.readout.value, isNull);
  });

  test('switched on at run time, it measures', () {
    PerfProbe.setRuntime(true);
    expect(PerfProbe.enabled, isTrue);
    final sw = PerfProbe.mark('inkWet');
    expect(sw, isNotNull);
    PerfProbe.done('inkWet', sw);
  });

  test('switched off again, it stops and clears the readout', () {
    PerfProbe.setRuntime(true);
    PerfProbe.setRuntime(false);
    expect(PerfProbe.enabled, isFalse);
    expect(PerfProbe.mark('page'), isNull);
    expect(PerfProbe.readout.value, isNull);
  });

  test('an ordinary page keeps the 2x scale', () {
    // A4 in points: 595 x 842.
    expect(pdfRenderScale(595, 842), 2.0);
    // A3, the largest sheet a slide is likely to be.
    expect(pdfRenderScale(842, 1191), 2.0);
  });

  test('a poster is capped, and the cap is the long side', () {
    // A0 in points: 2384 x 3370. At 2x that would be 32 megapixels.
    final s = pdfRenderScale(2384, 3370);
    expect(s, lessThan(1.0));
    expect(3370 * s, closeTo(kPdfMaxLongSidePx, 0.001));
    // The short side follows the same scale, so the page is not distorted.
    expect(2384 * s, closeTo(kPdfMaxLongSidePx * 2384 / 3370, 0.001));
  });
}
