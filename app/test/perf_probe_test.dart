// The perf probe is a measuring instrument, and an instrument that costs
// something in the builds nobody is measuring is a bug.
//
// It is a compile-time constant, so a normal build carries the call sites and
// nothing else: no timings callback, no stopwatch, no file. These pin that, and
// pin the contract the call sites rely on — `mark` hands back null when the
// probe is off and `done` takes that null without complaining.
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/core/perf_probe.dart';

void main() {
  test('off unless the build asked for it', () {
    expect(kPerfProbe, isFalse,
        reason: 'the test build passes no --dart-define=OPENOTE_PERF');
    expect(PerfProbe.enabled, isFalse);
  });

  test('a disabled probe measures nothing and opens no file', () {
    expect(PerfProbe.mark('inkWet'), isNull);
    expect(PerfProbe.mark('inkCommitted'), isNull);
    expect(PerfProbe.mark('page'), isNull);
    // The call sites hand the null straight back; that must be the whole cost.
    PerfProbe.done('inkWet', null);
    expect(PerfProbe.logPath, isNull);
  });
}
