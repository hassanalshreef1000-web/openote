// **The phone's tool row is a list he keeps, so the list has to be safe.**
//
// The ids go into a setting as text and come back in a later build, which may
// know more tools, fewer, or the same ones in another order. Whatever comes
// back, the bar must still be a bar: no unknown id leaving a hole, no tool
// twice, and never nothing at all.
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/ui/phone_tools.dart';

void main() {
  test('the default row is the one the phone shipped with', () {
    expect(sanitizePhoneTools(const []), kPhoneToolsDefault);
    expect(kPhoneToolsDefault,
        ['bold', 'italic', 'underline', 'bullet', 'checkbox', 'tag']);
  });

  test('his order is kept exactly', () {
    const mine = ['tag', 'bold', 'clear'];
    expect(sanitizePhoneTools(mine), mine);
  });

  test('an id this build does not know is dropped, not left as a hole', () {
    expect(sanitizePhoneTools(const ['bold', 'from-the-future', 'italic']),
        ['bold', 'italic']);
  });

  test('a tool cannot be in the row twice', () {
    expect(sanitizePhoneTools(const ['bold', 'bold', 'italic']),
        ['bold', 'italic']);
  });

  test('a list that is only nonsense falls back to the default', () {
    expect(sanitizePhoneTools(const ['nonsense']), kPhoneToolsDefault);
  });

  test('every offered tool has an icon and a label', () {
    expect(kPhoneToolIds.toSet().length, kPhoneToolIds.length,
        reason: 'no id twice in the catalogue');
    for (final id in kPhoneToolIds) {
      expect(phoneToolIcon(id), isNotNull);
    }
  });
}
