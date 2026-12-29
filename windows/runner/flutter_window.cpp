#include "flutter_window.h"

#include <optional>

#include "connection.h"
#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  location_channel_ = std::make_unique<LocationChannel>(
      flutter_controller_->engine()->messenger(), GetHandle());
  voice_channel_ = std::make_unique<VoiceChannel>(
      flutter_controller_->engine()->messenger());
  screen_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "holdfast/screen",
      &flutter::StandardMethodCodec::GetInstance());
  screen_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "keepOn") {
      result->NotImplemented();
      return;
    }
    const auto* on = std::get_if<bool>(call.arguments());
    // ES_CONTINUOUS holds the state until the next call; without
    // ES_DISPLAY_REQUIRED the display may sleep as usual again.
    SetThreadExecutionState(on && *on ? ES_CONTINUOUS | ES_DISPLAY_REQUIRED
                                      : ES_CONTINUOUS);
    result->Success();
  });
  connection_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "holdfast/connection",
      &flutter::StandardMethodCodec::GetInstance());
  connection_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "isFree") {
      result->Success(flutter::EncodableValue(IsConnectionFree()));
    } else if (call.method_name() == "hasInternet") {
      result->Success(flutter::EncodableValue(HasInternet()));
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  location_channel_ = nullptr;
  voice_channel_ = nullptr;
  screen_channel_ = nullptr;
  connection_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case LocationChannel::kResultMessage:
      // A location answer from a worker thread, delivered on this thread
      // because Flutter only takes replies here.
      LocationChannel::HandleResult(lparam);
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
