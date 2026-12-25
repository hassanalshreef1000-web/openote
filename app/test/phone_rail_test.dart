import 'package:flutter_test/flutter_test.dart';
import 'package:openote/ui/command_bar.dart' show PhoneToolRail;
import 'package:openote/ui/phone_tools.dart';

/// **Nothing in the rail is ever off the end.**
///
/// The rail's promise is that every tool he chose is on the screen at once, and
/// the promise is kept by arithmetic rather than by a scroll view: the buttons
/// share the height the rail has. These are the two ways that arithmetic could
/// be wrong — a tool too small to hit, or the column taller than the rail — and
/// the one way the promise could be broken at the source, a catalogue bigger
/// than the shortest phone can hold.
void main() {
  test('every tool fits the shortest phone without scrolling', () {
    // The shortest rail a phone in portrait can offer once the tabs and the
    // status bar have taken their share: about 520 logical pixels, which is a
    // 5" phone's page area in full screen.
    const shortest = 520.0;
    final count = kPhoneToolIds.length;
    final extent = PhoneToolRail.extentFor(shortest, count);
    expect(extent * count, lessThanOrEqualTo(shortest),
        reason: 'the column would be taller than the rail');
    expect(extent, greaterThanOrEqualTo(PhoneToolRail.minExtent),
        reason: 'a button would be too small to aim at');
  });

  test('a tall rail does not stretch a button into a band', () {
    // Nine tools on a tall phone: sharing the height alone would give each one
    // about 90px, which is a stripe rather than a button.
    expect(PhoneToolRail.extentFor(800, kPhoneToolIds.length),
        PhoneToolRail.maxExtent);
  });

  test('the extent shrinks as tools are added, and never below the floor', () {
    final a = PhoneToolRail.extentFor(250, 4);
    final b = PhoneToolRail.extentFor(250, 8);
    expect(b, lessThan(a));
    expect(PhoneToolRail.extentFor(100, 9), PhoneToolRail.minExtent);
  });

  test('the default row is a subset of what can be chosen', () {
    for (final id in kPhoneToolsDefault) {
      expect(kPhoneToolIds, contains(id));
    }
  });
}
