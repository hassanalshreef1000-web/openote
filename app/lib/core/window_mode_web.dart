/// Full screen in a browser: nothing to do.
///
/// The browser owns its own chrome, and a page cannot take the title bar away.
/// The app's full-screen switch therefore does nothing here rather than
/// pretending — the same choice `js_engine_web.dart` makes about the code
/// engine.
library;

Future<void> setFullScreen(bool on) async {}
