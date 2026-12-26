#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "location_channel.h"
#include "voice_channel.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The Windows location service for "Go to my location".
  std::unique_ptr<LocationChannel> location_channel_;

  // Spoken directions.
  std::unique_ptr<VoiceChannel> voice_channel_;

  // `holdfast/screen`, `keepOn(bool)`: keeps the display awake while
  // turn-by-turn guidance runs.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> screen_channel_;

  // Whether a download costs anything: `holdfast/connection`.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      connection_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
