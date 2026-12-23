// The pen's side button, set to move the page.
//
// The owner works with a stylus on a Windows tablet: "the sideways move must
// work with the pen too, not only with a finger, mouse or trackpad." Space-drag
// already pans with a pen, but that needs a keyboard, which a tablet has not
// got. So the side button can be set to pan, and these are the questions the
// canvas asks about it.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_ops.dart';
import 'package:openote/core/pen_buttons.dart';

void main() {
  test('the side button set to pan pans, whichever way the platform says so',
      () {
    // Windows: the runner reports the barrel bit and NO button bits at all —
    // the engine hard-codes WM_LBUTTONDOWN for a pen. This is the path his
    // tablet actually takes.
    expect(
        penGesturePans(
            kind: PointerDeviceKind.stylus,
            buttons: 0,
            heldWhileHovering: true,
            side: PenButtonAction.pan),
        isTrue);

    // Linux: the barrel arrives as a real button on a stylus.
    expect(
        penGesturePans(
            kind: PointerDeviceKind.stylus,
            buttons: kSecondaryButton,
            side: PenButtonAction.pan),
        isTrue);

    // Windows with Ink off: a vendor driver promotes the press to a mouse
    // right-click, and a pen in range is what makes that believable.
    expect(
        penGesturePans(
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryButton,
            penInRange: true,
            side: PenButtonAction.pan),
        isTrue);
  });

  test('and it is not a pan when the button is set to anything else', () {
    for (final side in PenButtonAction.values) {
      if (side == PenButtonAction.pan) continue;
      expect(
          penGesturePans(
              kind: PointerDeviceKind.stylus,
              buttons: kSecondaryButton,
              side: side),
          isFalse,
          reason: '$side must keep doing its own job');
      expect(
          penGesturePans(
              kind: PointerDeviceKind.stylus,
              buttons: 0,
              heldWhileHovering: true,
              side: side),
          isFalse,
          reason: '$side must keep doing its own job');
    }
  });

  test('a mouse on its own never pans, and the tail never pans', () {
    expect(
        penGesturePans(
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryButton,
            side: PenButtonAction.pan),
        isFalse,
        reason: 'a right-click drag is still a right-click drag');
    expect(
        penGesturePans(
            kind: PointerDeviceKind.invertedStylus,
            buttons: kSecondaryButton,
            side: PenButtonAction.pan),
        isFalse,
        reason: 'that end of a pen is an eraser and says so itself');
  });

  test('pan is a gesture, not a tool, and it never erases', () {
    expect(PenButtons.toolFor(PenButton.barrel, PenButtonAction.pan), isNull,
        reason: 'the canvas moves the page itself; there is no pan tool');
    expect(PenButtons.pans(PenButton.barrel, PenButtonAction.pan), isTrue);
    expect(PenButtons.erases(PenButton.barrel, PenButtonAction.pan), isFalse,
        reason: 'a pan must not rub anything out');
    for (final side in PenButtonAction.values) {
      expect(PenButtons.pans(0, side), isFalse,
          reason: 'no button held is not a pan, whatever it is set to');
    }
  });
}
