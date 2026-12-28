import 'dart:ui' show Offset, Size;

/// **Where the pen really is, when the platform forgot to turn the coordinates.**
///
/// Reported: an external pen tablet over OTG draws and hovers correctly in
/// portrait, and in landscape the ink and the hover ring land somewhere else.
/// The canvas itself does nothing wrong: every pointer path reads
/// `PointerEvent.localPosition` and maps it with pan and zoom only, and for a
/// finger that is right, because the engine delivers touch already turned into
/// the window's coordinates.
///
/// An absolute digitizer is a different story. Android maps the tablet's own
/// area onto the display, and before Android 14 it does not apply the display
/// rotation to it: Wacom documents exactly this - the Intuos mapping is wrong
/// when the device is horizontal, Android 8-13 have pen-input limitations in
/// that orientation, and Android 14 and later is the first that maps pen input
/// distortion-free in every orientation. So the app is handed coordinates in
/// the panel's own portrait axes, in a window that is landscape, and the point
/// has to be turned here.
///
/// **Turning it needs the rotation, and needs to be sure.** The two landscape
/// orientations need opposite turns, and Flutter does not expose the display
/// rotation - `MediaQuery` says landscape, not which way. So this class does two
/// things: it turns a point given the rotation, and it decides from the
/// coordinates themselves whether a device is sending unturned points at all.
/// That second part is what keeps a tablet whose driver IS rotated (any Android
/// 14 device) from being turned twice: its coordinates never fall outside the
/// window, so the evidence never appears and the mapping stays the identity.
class PenInputRotation {
  const PenInputRotation(this.rotation);

  /// The display rotation as Android reports it: 0 for the panel's own
  /// orientation, 1 and 3 for the two landscape orientations, 2 for upside
  /// down. Read from the platform; 0 means "no rotation", which is also what
  /// every platform without the concept reports.
  final int rotation;

  /// Whether a rotation is in play at all.
  bool get turns => rotation == 1 || rotation == 3;

  /// [raw] turned into a window of [window].
  ///
  /// In portrait this is the identity. In landscape the panel's long axis is the
  /// window's width, so the panel's y becomes the window's x, and the panel's x
  /// becomes the window's y measured from the far edge - which edge depends on
  /// which way the device was turned, and that is the whole reason [rotation]
  /// exists.
  Offset correct(Offset raw, Size window) {
    switch (rotation) {
      case 1:
        // ROTATION_90: the DRAWN GRAPHICS are turned 90 degrees clockwise, which
        // is the opposite of the physical turn of the device. Android documents
        // that exactly - "if the device is rotated 90 degrees counter-clockwise,
        // to compensate rendering will be rotated by 90 degrees clockwise and
        // thus the returned value here will be Surface.ROTATION_90" - and it is
        // the convention that matters here, because what is being undone is the
        // rotation of the content, not of the hand.
        //
        // Content turned clockwise: the panel's top-left corner is the window's
        // top-right, so the panel's y becomes the window's x measured from the
        // right edge, and the panel's x becomes the window's y.
        return Offset(window.width - raw.dy, raw.dx);
      case 3:
        // ROTATION_270: the graphics are turned 90 degrees counter-clockwise, so
        // the panel's top-left corner is the window's bottom-left.
        return Offset(raw.dy, window.height - raw.dx);
      case 2:
        return Offset(window.width - raw.dx, window.height - raw.dy);
      default:
        return raw;
    }
  }

  /// **Whether [raw] is proof that this device's coordinates WERE turned.**
  ///
  /// The other half of the evidence, and the half that keeps a correct device
  /// from being turned by accident: in a landscape window the panel's portrait
  /// width is the window's HEIGHT, so an unturned coordinate can never have an x
  /// beyond it - while a turned one reaches the window's full width all the
  /// time. One point out there settles it, and the canvas then never flips.
  bool provesTurned(Offset raw, Size window) {
    if (!turns || window.isEmpty) return false;
    return raw.dx > window.height;
  }

  /// **Whether [raw] is proof that this device's coordinates were not turned.**
  ///
  /// A turned coordinate cannot be outside the window - it was produced in the
  /// window's own space. An unturned one can be, whenever the pen is over the
  /// part of the panel that lies beyond the window's edge: in landscape the
  /// panel's height is the window's width, so the panel's y reaches past the
  /// window's height for anything but the first strip of the tablet.
  ///
  /// The turned point must also land inside, so a stray event from somewhere
  /// else entirely is not mistaken for evidence.
  bool provesUnturned(Offset raw, Size window) {
    if (!turns || window.isEmpty) return false;
    final outside = raw.dx < 0 ||
        raw.dy < 0 ||
        raw.dx > window.width ||
        raw.dy > window.height;
    if (!outside) return false;
    final turned = correct(raw, window);
    return turned.dx >= 0 &&
        turned.dy >= 0 &&
        turned.dx <= window.width &&
        turned.dy <= window.height;
  }
}

/// Whether one pen point is turned, before anything is turned.
enum PenPointDecision { keep, turn }

/// **The whole decision, in one place, so it can be tested without a canvas.**
///
/// The order is the order the reasons matter in:
///
///  1. **No rotation in play means keep.** Portrait, and every platform that
///     reports no rotation, is the identity - whatever the person chose, and
///     whatever evidence has been seen. This is the rule that protects the
///     orientation he studies in: "Turn it" in portrait must be the identity,
///     not a turn of nothing.
///  2. **A proof that the coordinates WERE turned means keep.** One pen point
///     beyond the panel's own width settles it, and it settles it for good.
///  3. **A proof that they were not means turn**, and stays true.
///  4. **The person's choice decides when there is no proof**: "Turn it" turns
///     from the first touch, "Don't turn it" never does, Automatic waits for
///     the evidence above.
PenPointDecision penPointDecision({
  required int rotation,
  required bool forceTurn,
  required bool neverTurn,
  required bool provedTurned,
  required bool provedUnturned,
  required Offset raw,
  required Size window,
}) {
  final turn = PenInputRotation(rotation);
  // 1. Portrait, or no rotation reported at all: nothing to turn.
  if (!turn.turns) return PenPointDecision.keep;
  // 2. This device's coordinates arrive already turned.
  if (provedTurned || turn.provesTurned(raw, window)) return PenPointDecision.keep;
  // 3. This device's coordinates arrive unturned, and here is the proof.
  if (provedUnturned || turn.provesUnturned(raw, window)) {
    return PenPointDecision.turn;
  }
  // 4. No proof either way: the person's answer, or nothing.
  if (neverTurn) return PenPointDecision.keep;
  if (forceTurn) return PenPointDecision.turn;
  return PenPointDecision.keep;
}
