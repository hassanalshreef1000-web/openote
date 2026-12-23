// **Splitting a stroke must not depend on channels the format makes optional.**
//
// The area eraser cuts a stroke where the eraser crosses it and keeps the runs
// on either side. `x` and `y` are the stroke; `p` (pressure), `t` (time) and
// `tx`/`ty` (tilt) are optional, and every stroke imported from OneNote carries
// an empty `t`. Slicing that empty list threw `RangeError` from inside the
// pointer handler, so the erase gesture died on imported handwriting: the ring
// appeared, nothing was rubbed out, and the app logged an exception nobody was
// looking at.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/model/models.dart';

Stroke _stroke({bool withChannels = true}) => Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 2.5,
      x: [0, 10, 20, 30],
      y: [0, 10, 20, 30],
      p: withChannels ? [0.5, 0.5, 0.5, 0.5] : const [],
      t: withChannels ? [0, 8, 16, 24] : const [],
      tx: withChannels ? [1, 1, 1, 1] : const [],
      ty: withChannels ? [2, 2, 2, 2] : const [],
      strokeStart: 1000,
    );

void main() {
  test('a fragment keeps the points it was given and nothing else', () {
    final source = _stroke();
    final frag = source.slice(1, 3);
    expect(frag.x, [10.0, 20.0]);
    expect(frag.y, [10.0, 20.0]);
    // Every per-point channel is carried, or erasing would quietly strip
    // pressure and tilt from the runs it leaves behind.
    expect(frag.p, [0.5, 0.5]);
    expect(frag.t, [8, 16]);
    expect(frag.tx, [1, 1]);
    expect(frag.ty, [2, 2]);
    // The origin the offsets in `t` are measured from travels with them.
    expect(frag.strokeStart, 1000);
    // A fragment is its own stroke.
    expect(frag.id, isNot(source.id));
    expect(frag.size, 2.5);
    expect(frag.colorHex, '#211F1B');
  });

  test('a stroke with no timing, pressure or tilt still splits', () {
    // This is the shape of every stroke that came from OneNote.
    final frag = _stroke(withChannels: false).slice(1, 3);
    expect(frag.x, [10.0, 20.0]);
    expect(frag.y, [10.0, 20.0]);
    expect(frag.p, isEmpty);
    expect(frag.t, isEmpty);
    expect(frag.tx, isEmpty);
    expect(frag.ty, isEmpty);
  });

  test('a channel shorter than the points is dropped, not sliced', () {
    // Files in the wild are not all tidy: a `t` that stops halfway must not
    // take the erase gesture down with it.
    final s = Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 2.5,
      x: [0, 10, 20, 30],
      y: [0, 10, 20, 30],
      t: [0, 8],
    );
    final frag = s.slice(2, 4);
    expect(frag.x, [20.0, 30.0]);
    expect(frag.t, isEmpty);
  });

  test('a fragment of the whole stroke is the same stroke', () {
    final s = _stroke();
    final all = s.slice(0, s.x.length);
    expect(all.x, s.x);
    expect(all.y, s.y);
    expect(all.bounds(), s.bounds());
  });
}
