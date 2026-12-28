import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// **Which way the display is turned, as the platform reports it.**
///
/// Only one thing needs this: an external pen tablet whose coordinates the
/// platform did not turn ([PenInputRotation]). Compensating for that means
/// turning them by 90 degrees, and the two landscape orientations need opposite
/// turns - which is a fact about the device in the hand, not about the layout,
/// and Flutter does not expose it. `MediaQuery` says landscape; it does not say
/// which way.
///
/// So the answer comes from the platform, in the same way the app already asks
/// about pen buttons and window modes: a small channel, answered by
/// `Display.getRotation()` on Android. Every other platform, and any build whose
/// native side does not answer, reports 0 - no rotation - which is the identity
/// and leaves the canvas exactly as it is today.
abstract final class DisplayRotation {
  static const MethodChannel channel = MethodChannel('openote/display');

  /// Android's rotation constants: 0 natural, 1 and 3 the two landscape
  /// orientations, 2 upside down.
  static final ValueNotifier<int> value = ValueNotifier<int>(0);

  /// Ask the platform, and keep the answer. Called when the canvas starts and
  /// whenever the view's metrics change - which is what a rotation is.
  static Future<void> refresh() async {
    try {
      final r = await channel.invokeMethod<int>('rotation');
      if (r == null) return;
      final turn = r & 3;
      if (value.value != turn) value.value = turn;
    } catch (_) {
      // No channel on this platform: no rotation to report, and nothing to fix.
      if (value.value != 0) value.value = 0;
    }
  }

  /// Visible for tests: the value a fake platform would answer with.
  @visibleForTesting
  static void setForTest(int rotation) => value.value = rotation & 3;
}
