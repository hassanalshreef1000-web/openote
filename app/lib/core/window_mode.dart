/// The window's frame, which only the platform can change.
///
/// The conditional import is the seam the capability check uses elsewhere: the
/// native half talks to the runner's message channel, the web half is empty,
/// and nothing above this file has to know which one it got.
library;

import 'window_mode_native.dart'
    if (dart.library.js_interop) 'window_mode_web.dart' as impl;

/// Take the window's frame away ([on] true) or give it back.
Future<void> setFullScreen(bool on) => impl.setFullScreen(on);
