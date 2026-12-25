// Sideways panning: the page can be moved left past its own right edge, so the
// empty canvas beside it — where somebody writing next to an open PDF needs to
// get to — is reachable without zooming out first.
//
// Reported: "I want to be able to move right and left. You only move right and
// left by zooming out then zoom in where you want."
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/canvas/canvas_controller.dart';

void main() {
  test('a page narrower than the window can be moved sideways', () {
    final c = CanvasController()
      ..viewport = const Size(1920, 900)
      ..pageSize = const Size(1100, 1400);

    expect(c.offset, Offset.zero, reason: 'the page opens anchored top-left');

    c.panBy(const Offset(-400, 0));
    expect(c.offset.dx, -400,
        reason: 'the empty canvas beside the page is in reach');

    // ...but the page is never lost: a sliver of it stays on screen.
    c.panBy(const Offset(-100000, 0));
    expect(c.offset.dx, CanvasController.panMinVisible - 1100);
    expect(c.offset.dx + 1100, CanvasController.panMinVisible,
        reason: 'the page\'s right edge is still on screen');

    // The left edge is still a wall.
    c.panBy(const Offset(100000, 0));
    expect(c.offset.dx, 0);
  });

  test('a page wider than the window keeps its own range, plus the slack', () {
    final c = CanvasController()
      ..viewport = const Size(1200, 900)
      ..pageSize = const Size(1700, 1400);

    c.panBy(const Offset(-200, 0));
    expect(c.offset.dx, -200, reason: 'the old range still works');

    c.panBy(const Offset(-100000, 0));
    expect(c.offset.dx, CanvasController.panMinVisible - 1700,
        reason: 'and it carries on past the page edge to the slack');
  });

  test('the sideways bar travels exactly as far as the page can', () {
    // The horizontal scroll bar is the instrument for sideways position, and it
    // must not offer a journey the clamp refuses — nor hide when there is one.
    final c = CanvasController()
      ..viewport = const Size(1920, 900)
      ..pageSize = const Size(1100, 1400);

    // 1100 wide, of which 160 must stay on screen.
    expect(c.horizontalTravel, 1100 - CanvasController.panMinVisible);

    // Dragging the thumb to its far end is the same journey as dragging the
    // page: it lands on the clamp, not past it.
    c.panBy(Offset(-c.horizontalTravel, 0));
    expect(c.offset.dx, CanvasController.panMinVisible - 1100);
    c.panBy(Offset(-c.horizontalTravel, 0));
    expect(c.offset.dx, CanvasController.panMinVisible - 1100,
        reason: 'the far end of the bar is the far end of the page');

    // A page narrower than the sliver has nowhere to go, so the bar is not
    // drawn at all.
    final narrow = CanvasController()
      ..viewport = const Size(1920, 900)
      ..pageSize = const Size(120, 900);
    expect(narrow.horizontalTravel, 0);
  });

  test('vertical clamping is untouched', () {
    final c = CanvasController()
      ..viewport = const Size(1200, 900)
      ..pageSize = const Size(1100, 1400);

    c.panBy(const Offset(0, -100));
    expect(c.offset.dy, -100);
    c.panBy(const Offset(0, -100000));
    expect(c.offset.dy, -500, reason: 'the page bottom, as before');
    c.panBy(const Offset(0, 100000));
    expect(c.offset.dy, 0, reason: 'and the top, as before');
  });
}
