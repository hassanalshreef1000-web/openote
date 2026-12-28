// **Where a pen tablet's point lands when the platform did not turn it.**
//
// The report: a Veikk tablet over OTG draws and hovers correctly in portrait, and
// in landscape the ink and the hover ring land somewhere else. The canvas trusts
// `PointerEvent.localPosition`, which is right for a finger because the engine
// turns touch itself - but an absolute digitizer on Android before 14 arrives in
// the panel's own axes. See [PenInputRotation].
//
// This pins the arithmetic, which is the part that can be wrong quietly: the two
// landscape orientations need OPPOSITE turns, and a turn applied in the wrong
// direction puts the pen at the mirrored point, which looks plausible and is
// useless.
import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/pen_input_rotation.dart';

void main() {
  // A 7-inch tablet held in landscape: the panel is 800x1280 in portrait, so the
  // window is 1280x800 and an unturned pen point can reach y = 1280.
  const window = Size(1280, 800);

  test('in portrait the mapping is the identity', () {
    const r = PenInputRotation(0);
    for (final p in [const Offset(0, 0), const Offset(400, 600), const Offset(799, 1279)]) {
      expect(r.correct(p, const Size(800, 1280)), p);
    }
    expect(r.turns, isFalse);
  });

  test('the two landscape orientations turn opposite ways', () {
    // The panel's top-left corner is the window's bottom-left when the device is
    // turned one way, and the window's top-right when it is turned the other.
    // ROTATION_90 is the graphics turned 90 degrees CLOCKWISE (Android says so
    // in as many words, and the direction that has to be undone is the
    // graphics', not the hand's), so the panel's top-left corner lands at the
    // window's top-right.
    expect(const PenInputRotation(1).correct(Offset.zero, window),
        const Offset(1280, 0));
    expect(const PenInputRotation(3).correct(Offset.zero, window),
        const Offset(0, 800));

    // And the same point, both ways: mirrored, which is exactly why the
    // direction cannot be guessed and has to come from the platform.
    const raw = Offset(100, 1200);
    expect(const PenInputRotation(1).correct(raw, window), const Offset(80, 100));
    expect(const PenInputRotation(3).correct(raw, window), const Offset(1200, 700));
  });

  test('a turn keeps every point of the panel inside the window', () {
    for (final rotation in [1, 3]) {
      final r = PenInputRotation(rotation);
      for (final raw in [
        Offset.zero,
        const Offset(800, 1280),
        const Offset(0, 1280),
        const Offset(800, 0),
        const Offset(400, 640),
      ]) {
        final p = r.correct(raw, window);
        expect(p.dx, inInclusiveRange(0, window.width), reason: 'x at $raw');
        expect(p.dy, inInclusiveRange(0, window.height), reason: 'y at $raw');
      }
    }
  });

  test('unturned coordinates are proved by a point outside the window', () {
    // In landscape the panel's height is the window's width, so the pen reaches
    // past the window's height for all but the first strip of the tablet.
    const r = PenInputRotation(1);
    expect(r.provesUnturned(const Offset(100, 1200), window), isTrue);
    expect(r.provesUnturned(const Offset(100, 300), window), isFalse);
    // A point from nowhere at all is not evidence: it does not turn into a point
    // on the screen either.
    expect(r.provesUnturned(const Offset(5000, 5000), window), isFalse);
  });

  test('a device whose coordinates ARE turned is never touched', () {
    // This is the Android 14 case, and the reason the decision is made from the
    // coordinates rather than from the platform version: every point of a turned
    // device is inside the window, so there is never any evidence, and the
    // mapping stays the identity however the device is held.
    for (final rotation in [1, 3]) {
      final r = PenInputRotation(rotation);
      for (final p in [
        Offset.zero,
        const Offset(1279, 799),
        const Offset(640, 400),
      ]) {
        expect(r.provesUnturned(p, window), isFalse, reason: '$p at $rotation');
      }
    }
  });

  test('a point past the panel width proves the coordinates WERE turned', () {
    // The other half of the evidence. In a landscape window the panel's
    // portrait width is the window's height, so an unturned coordinate can never
    // have an x beyond it; a turned one reaches the window's full width all the
    // time. This is what keeps a built-in pen - correctly mapped, and an Android
    // 14 tablet - from being turned by accident.
    const r = PenInputRotation(1);
    expect(r.provesTurned(const Offset(1100, 400), window), isTrue);
    expect(r.provesTurned(const Offset(700, 400), window), isFalse);
    // And with no rotation in play, nothing is ever proved either way.
    expect(const PenInputRotation(0).provesTurned(const Offset(1100, 400), window),
        isFalse);
  });

  test('no rotation means no evidence, on any input', () {
    // A finger, or a tablet held in portrait: nothing to fix and nothing to
    // learn, so a stray coordinate cannot switch the correction on.
    const r = PenInputRotation(0);
    expect(r.provesUnturned(const Offset(100, 1200), window), isFalse);
  });

  group('the decision, which is what the canvas acts on', () {
    // A point outside the window: the proof that this device's coordinates were
    // not turned. And one inside: no proof either way.
    const outside = Offset(100, 1200);
    const inside = Offset(100, 300);

    PenPointDecision decide({
      int rotation = 1,
      bool forceTurn = false,
      bool neverTurn = false,
      bool provedTurned = false,
      bool provedUnturned = false,
      Offset raw = inside,
    }) =>
        penPointDecision(
          rotation: rotation,
          forceTurn: forceTurn,
          neverTurn: neverTurn,
          provedTurned: provedTurned,
          provedUnturned: provedUnturned,
          raw: raw,
          window: window,
        );

    test('PORTRAIT IS THE IDENTITY IN ALL THREE MODES', () {
      // The one outcome that must never happen: a change to the orientation he
      // studies in. Rotation 0 keeps every point, whatever the person chose and
      // whatever evidence is on record - and "Turn it" in portrait is not a turn
      // of nothing, it is no turn at all.
      for (final force in [false, true]) {
        for (final never in [false, true]) {
          for (final proved in [false, true]) {
            expect(
                decide(
                    rotation: 0,
                    forceTurn: force,
                    neverTurn: never,
                    provedTurned: proved,
                    provedUnturned: proved,
                    raw: outside),
                PenPointDecision.keep,
                reason: 'rotation 0 turned a point (force=$force never=$never '
                    'proved=$proved)');
            expect(
                decide(
                    rotation: 2,
                    forceTurn: force,
                    neverTurn: never,
                    provedTurned: proved,
                    provedUnturned: proved,
                    raw: outside),
                PenPointDecision.keep,
                reason: 'rotation 2 turned a point');
          }
        }
      }
    });

    test('automatic waits for proof, then turns and stays turned', () {
      expect(decide(raw: inside), PenPointDecision.keep);
      expect(decide(raw: outside), PenPointDecision.turn);
      // Once proved, every later point is turned - including the ones that fall
      // inside the window and prove nothing on their own.
      expect(decide(raw: inside, provedUnturned: true), PenPointDecision.turn);
    });

    test('a device that IS turned is never turned again', () {
      expect(decide(raw: const Offset(1100, 400)), PenPointDecision.keep);
      expect(decide(raw: const Offset(1100, 400), provedTurned: true),
          PenPointDecision.keep);
      // And proof of turned beats the person forcing a turn: turning a device
      // that already reports window coordinates would double the error.
      expect(
          decide(
              raw: const Offset(1100, 400), provedTurned: true, forceTurn: true),
          PenPointDecision.keep);
    });

    test('the forced answers are what he chose', () {
      // Turn it: from the very first touch, before any proof.
      expect(decide(forceTurn: true), PenPointDecision.turn);
      // Don't turn it: never, even with proof on record.
      expect(decide(neverTurn: true, provedUnturned: true),
          PenPointDecision.keep);
    });
  });
}
