#ifndef RUNNER_WINDOW_MODE_H_
#define RUNNER_WINDOW_MODE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// **Full screen, which Flutter's Windows embedder does not offer.**
//
// `SystemChrome.setEnabledSystemUIMode` is a mobile API: on Windows it answers
// nothing and the window keeps its frame. The only way to give the page the
// whole screen — the title bar and the Windows chrome gone, not just the app's
// own chrome — is to change the window's own style, and that is native code.
//
// Asked for with the docked toolbar: *"A real full-screen mode, toggled with
// F11… hides the title bar and Windows chrome and gives the page the whole
// screen. The sidebar and the bar keep whatever state he left them in."* The
// last part is why this touches nothing but the window: the app's own layout is
// exactly as it was, only the frame around it is gone.
//
// **It remembers what it took away.** Turning full screen on saves the window's
// style and its placement, and turning it off puts both back — so leaving full
// screen returns to the same size, in the same place, on the same monitor, not
// to a default-sized window.
class WindowMode {
 public:
  explicit WindowMode(flutter::BinaryMessenger* messenger);

  /// The top-level window to act on. Called once, from `FlutterWindow::OnCreate`.
  void SetTarget(HWND window) { window_ = window; }

 private:
  void SetFullScreen(bool on);

  HWND window_ = nullptr;
  bool full_ = false;
  WINDOWPLACEMENT saved_placement_{};
  LONG_PTR saved_style_ = 0;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_WINDOW_MODE_H_
