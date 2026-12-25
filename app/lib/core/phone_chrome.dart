/// **The phone's own chrome: the status bar and the gesture bar.**
///
/// The desktop's full screen is a window style the runner sets (F11,
/// `window_mode`). A phone has no window to restyle, and the equivalent is the
/// system UI mode: `immersiveSticky` takes the status and navigation bars away
/// and lets a swipe from the edge bring them back for a moment, which is what
/// every writing app on Android does. Nothing here runs on a computer or in a
/// browser: `setEnabledSystemUIMode` is a no-op there, and the guard keeps the
/// desktop's window behaviour in one place.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../ui/device_class.dart' show isTouchPlatform;

/// Take the system bars away ([on] true) or give them back.
Future<void> applyPhoneSystemUi(bool on) async {
  if (kIsWeb || !isTouchPlatform) return;
  try {
    await SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  } catch (_) {
    // A platform that will not answer (an old Android, a test) keeps its bars
    // and the app keeps working: the app's own bar still goes away, which is
    // the half that is ours to guarantee.
  }
}
