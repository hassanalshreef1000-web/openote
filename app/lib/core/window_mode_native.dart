/// Full screen on a desktop window, asked of the runner.
///
/// **Flutter has no desktop API for this.** `SystemChrome`'s UI modes are a
/// mobile concept: on Windows the call returns without doing anything and the
/// window keeps its title bar. The frame belongs to the operating system, so
/// changing it is native code — `windows/runner/window_mode.cpp` holds the
/// style, the monitor rectangle and the placement that puts it all back.
///
/// Nothing here throws into the caller: a build without the runner hook (the
/// web, a test) simply does nothing, which is the same answer the window would
/// give.
library;

import 'dart:io' show Platform;

import 'package:flutter/services.dart';

const _channel = MethodChannel('openote/window_mode');

/// Take the window's frame away ([on] true) or give it back.
Future<void> setFullScreen(bool on) async {
  if (!Platform.isWindows) return;
  try {
    await _channel.invokeMethod<void>('setFullScreen', on);
  } catch (_) {
    // No runner hook in this build: the app is still usable, it just keeps its
    // frame. Silence is the right answer here — there is nothing a writer can
    // do about it, and a dialog about a window style would be noise.
  }
}
