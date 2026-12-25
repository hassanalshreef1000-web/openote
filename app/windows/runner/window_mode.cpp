#include "window_mode.h"

#include <flutter/standard_method_codec.h>

#include <variant>

WindowMode::WindowMode(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger,
          "openote/window_mode",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "setFullScreen") {
          result->NotImplemented();
          return;
        }
        const auto* on = std::get_if<bool>(call.arguments());
        if (on == nullptr) {
          result->Error("bad_args", "setFullScreen takes a bool");
          return;
        }
        SetFullScreen(*on);
        result->Success();
      });
}

void WindowMode::SetFullScreen(bool on) {
  if (window_ == nullptr || on == full_) return;

  if (on) {
    saved_placement_.length = sizeof(saved_placement_);
    if (!GetWindowPlacement(window_, &saved_placement_)) return;
    saved_style_ = GetWindowLongPtr(window_, GWL_STYLE);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (!GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return;
    }
    // The frame goes, and the window covers the monitor's whole rectangle —
    // the taskbar's strip included, because that is what "the whole screen"
    // means. WS_POPUP alone would leave the resize border behind, so the
    // overlapped style is what is removed.
    SetWindowLongPtr(window_, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
    SetWindowPos(window_, HWND_TOP, monitor.rcMonitor.left,
                 monitor.rcMonitor.top,
                 monitor.rcMonitor.right - monitor.rcMonitor.left,
                 monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    full_ = true;
    return;
  }

  SetWindowLongPtr(window_, GWL_STYLE, saved_style_);
  SetWindowPlacement(window_, &saved_placement_);
  SetWindowPos(window_, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                   SWP_FRAMECHANGED);
  full_ = false;
}
