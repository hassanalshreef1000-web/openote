// **What a long stroke costs to save, not just to draw.**
//
// The raster measurement (`ink_long_stroke_cost_test.dart`) shows the settled
// layer's raster growing with the stroke: 5.5 ms at 500 points, 19.6 at 2,000,
// 37.6 at 5,000, 66.8 at 10,000, and a committed-layer frame 13 to 81 ms at the
// same sizes. That is the drawing half. The other half is what happens right
// after a pen-up or an erase sample, on the UI thread:
//
//  * `AppState.pushUndo` takes `_snapshot()`, which is a `jsonEncode` of the
//    whole page - every stroke's points, written out as decimal text;
//  * the ink block is written to the store as a blob, `InkCodec.encode` with
//    deflate, which is a zlib level-9 compress of the same points.
//
// Both scale with the number of points on the page, and both are synchronous.
// This measures them at the sizes a long single stroke actually reaches, so the
// fix can be chosen from numbers: move the encode off the thread, snapshot
// lazily, or both.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/ink/ink_codec.dart';
import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';

Stroke longStroke(int points) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 3,
      x: [for (var k = 0; k < points; k++) 40.0 + k * 0.9],
      y: [for (var k = 0; k < points; k++) 300.0 + 120 * _sin(k / 7)],
      p: [for (var k = 0; k < points; k++) 0.5],
      t: [for (var k = 0; k < points; k++) k * 8],
    );

double _sin(double v) {
  var x = v % 6.283185307179586;
  if (x > 3.141592653589793) x -= 6.283185307179586;
  final x2 = x * x;
  return x * (1 - x2 / 6 + x2 * x2 / 120 - x2 * x2 * x2 / 5040);
}

void report(String what, int micros, {int bytes = 0}) {
  // ignore: avoid_print
  print('SAVE $what: ${(micros / 1000).toStringAsFixed(1)}ms'
      '${bytes > 0 ? ' bytes=$bytes' : ''}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a long stroke: the undo snapshot and the ink blob', () {
    for (final n in [500, 2000, 5000, 10000]) {
      final s = longStroke(n);

      // The undo snapshot: `jsonEncode` of the block's content, which is what
      // `AppState._snapshot` does for the page.
      final content = <String, dynamic>{
        kStrokesKey: [for (var k = 0; k < 3; k++) s.toJson()],
      };
      var sw = Stopwatch()..start();
      final text = jsonEncode(content);
      sw.stop();
      report('$n points x3, undo snapshot jsonEncode', sw.elapsedMicroseconds,
          bytes: text.length);

      // The ink blob: the codec with deflate, which is zlib level 9 over the
      // quantised columns.
      sw = Stopwatch()..start();
      final blob = InkCodec.encode([s], originX: 0, originY: 0);
      sw.stop();
      report('$n points, ink blob encode (deflate)', sw.elapsedMicroseconds,
          bytes: blob.length);

      // And reading it back, which happens on page open.
      sw = Stopwatch()..start();
      final back = InkCodec.decode(blob, originX: 0, originY: 0);
      sw.stop();
      report('$n points, ink blob decode', sw.elapsedMicroseconds,
          bytes: back.length);
    }
  });
}
