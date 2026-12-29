// **A sample the screen cannot show is not worth a point.**
//
// Reported: *"Openote lags when he makes strokes"* on a Windows tablet with a
// pen bridged into the system, which reports far more samples a second than a
// finger does. Every one of those samples became a point in the stroke: a
// slice of the outline solve, a point in the saved blob, and a piece of the
// settled layer to bake. Most of them are a fraction of a screen pixel from
// the one before, so none of that work changes a pixel.
//
// The rule is [keepSample]. Two things must not break with it: the first point
// of a stroke, and the point where the pen stopped.
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_shapes.dart';

void main() {
  bool keep({
    bool hasPoints = true,
    double dx = 0,
    double dy = 0,
    double scale = 1,
    double pressure = 0.5,
    double lastPressure = 0.5,
  }) =>
      keepSample(
        hasPoints: hasPoints,
        dx: dx,
        dy: dy,
        scale: scale,
        pressure: pressure,
        lastPressure: lastPressure,
      );

  test('the first point of a stroke is always kept', () {
    expect(keep(hasPoints: false), isTrue);
  });

  test('a sample under half a screen pixel is dropped, and one over is kept',
      () {
    expect(keep(dx: 0.2, dy: 0.1), isFalse);
    expect(keep(dx: 0.6), isTrue);
    expect(keep(dx: 0.0, dy: 0.9), isTrue);
  });

  test('the threshold is in screen pixels, so zooming does not change what is visible',
      () {
    // At 4x, 0.2 page px is 0.8 screen px: visible, so kept.
    expect(keep(dx: 0.2, scale: 4), isTrue);
    // At 0.25x, 1 page px is 0.25 screen px: not visible, so dropped.
    expect(keep(dx: 1.0, scale: 0.25), isFalse);
  });

  test('A PRESSURE STEP IS KEPT EVEN WHEN THE PEN BARELY MOVED', () {
    // The line's width changed, which is visible; the position did not.
    expect(keep(dx: 0.01, pressure: 0.7, lastPressure: 0.5), isTrue);
    expect(keep(dx: 0.01, pressure: 0.52, lastPressure: 0.5), isFalse);
  });
}
